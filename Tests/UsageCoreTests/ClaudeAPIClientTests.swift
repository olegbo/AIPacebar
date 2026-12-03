import Foundation
import Testing
@testable import UsageCore

final class MockURLProtocol: URLProtocol {
    nonisolated(unsafe) static var handler: ((URLRequest) -> (Int, Data))?
    nonisolated(unsafe) static var requests: [URLRequest] = []

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func stopLoading() {}

    override func startLoading() {
        Self.requests.append(request)
        let (status, body) = Self.handler?(request) ?? (500, Data())
        let response = HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: nil, headerFields: nil)!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: body)
        client?.urlProtocolDidFinishLoading(self)
    }
}

struct StubCredentials: CredentialsSource {
    var result: Result<OAuthCredentials, Error>
    func load() async throws -> OAuthCredentials { try result.get() }
}

struct StubProvider: UsageProvider {
    let provider = ProviderID.claude
    var result: Result<LimitWindow, Error>
    func fetchWeekly() async throws -> LimitWindow { try result.get() }
}

@Suite(.serialized) struct ClaudeAPIClientTests {
    let now = Date(timeIntervalSince1970: 1_800_000_000)
    /// Trimmed from a real response (Dec 2026): a window not started is a whole null, and the
    /// weekly limit comes both in `limits` and in `seven_day`, rounded and precise.
    let weekly = #"""
    {"five_hour":null,
     "seven_day":{"utilization":87.0,"utilization_precise":86.6,"resets_at":"2027-01-15T12:00:00.123456+00:00","limit_dollars":null},
     "limits":[{"kind":"weekly_scoped","group":"weekly","percent":12,"severity":"normal","resets_at":"2027-01-15T12:00:00.1+00:00",
                "scope":{"model":{"id":null,"display_name":"Fable"},"surface":null},"is_active":false,"percent_precise":11.5},
               {"kind":"weekly_all","group":"weekly","percent":87,"severity":"normal","resets_at":"2027-01-15T12:00:00.387781+00:00",
                "scope":null,"is_active":true,"percent_precise":86.6}]}
    """#

    func makeClient(token: OAuthCredentials? = OAuthCredentials(accessToken: "tok", expiresAt: nil),
                    status: Int = 200, body: String? = nil) -> ClaudeAPIClient {
        MockURLProtocol.requests = []
        let reply = body ?? weekly
        MockURLProtocol.handler = { _ in (status, Data(reply.utf8)) }
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [MockURLProtocol.self]
        let source = StubCredentials(result: token.map { .success($0) } ?? .failure(UsageClientError.claudeAPITokenMissing))
        return ClaudeAPIClient(credentials: source, session: URLSession(configuration: config), now: { [now] in now })
    }

    @Test func readsLiveWeeklyLimitAndMarksItFresh() async throws {
        let window = try await makeClient().fetchWeekly()
        #expect(window.utilization == 86.6)
        #expect(window.updatedAt == now)
        let request = try #require(MockURLProtocol.requests.first)
        #expect(request.url?.absoluteString == "https://api.anthropic.com/api/oauth/usage")
        #expect(request.value(forHTTPHeaderField: "Authorization") == "Bearer tok")
        #expect(request.value(forHTTPHeaderField: "anthropic-beta") == "oauth-2025-04-20")
    }

    @Test func rejectedTokenAsksToRunClaude() async {
        await #expect(throws: UsageClientError.claudeAPIUnauthorized) { try await makeClient(status: 401).fetchWeekly() }
    }

    @Test func expiredTokenIsNotSent() async {
        let client = makeClient(token: OAuthCredentials(accessToken: "tok", expiresAt: now.addingTimeInterval(-1)))
        await #expect(throws: UsageClientError.claudeAPIUnauthorized) { try await client.fetchWeekly() }
        #expect(MockURLProtocol.requests.isEmpty)
    }

    @Test func serverErrorKeepsItsCode() async {
        await #expect(throws: UsageClientError.claudeAPI(503)) { try await makeClient(status: 503).fetchWeekly() }
    }

    @Test func responseWithoutWeeklyWindow() async {
        await #expect(throws: UsageClientError.noWeeklyLimit) {
            try await makeClient(body: #"{"seven_day":null}"#).fetchWeekly()
        }
    }

    @Test func missingToken() async {
        await #expect(throws: UsageClientError.claudeAPITokenMissing) { try await makeClient(token: nil).fetchWeekly() }
    }

    @Test func accountWideLimitWinsOverTheOldField() throws {
        let body = #"{"seven_day":{"utilization":40.0,"resets_at":"2027-01-15T12:00:00Z"},"limits":[{"kind":"weekly_all","percent":41,"percent_precise":40.6,"resets_at":"2027-01-16T12:00:00Z"}]}"#
        let window = try #require(try ClaudeAPIClient.weeklyWindow(Data(body.utf8), fetchedAt: now))
        #expect(window.utilization == 40.6)
        #expect(window.resetsAt == ClaudeAPIClient.iso8601("2027-01-16T12:00:00Z"))
    }

    @Test func oldFieldWhenTheListLacksTheLimit() throws {
        let precise = #"{"seven_day":{"utilization":40.0,"utilization_precise":39.7,"resets_at":"2027-01-15T12:00:00Z"},"limits":[{"kind":"weekly_scoped","percent":5}]}"#
        #expect(try ClaudeAPIClient.weeklyWindow(Data(precise.utf8), fetchedAt: now)?.utilization == 39.7)
        let rounded = #"{"seven_day":{"utilization":40.0,"resets_at":"2027-01-15T12:00:00Z"}}"#
        #expect(try ClaudeAPIClient.weeklyWindow(Data(rounded.utf8), fetchedAt: now)?.utilization == 40)
        // An entry without numbers falls through to the old field instead of failing.
        let empty = #"{"seven_day":{"utilization":40.0,"resets_at":"2027-01-15T12:00:00Z"},"limits":[{"kind":"weekly_all","percent":null,"resets_at":null}]}"#
        #expect(try ClaudeAPIClient.weeklyWindow(Data(empty.utf8), fetchedAt: now)?.utilization == 40)
    }

    @Test func oddEntriesDoNotSinkTheResponse() throws {
        // An entry of an unknown kind with other types, and a broken seven_day next to a good list.
        let body = #"{"seven_day":{"utilization":"n/a"},"limits":[{"kind":"model_cap","resets_at":1733000000,"percent":{"x":1}},"junk",{"kind":"weekly_all","percent_precise":40.6,"resets_at":"2027-01-16T12:00:00Z"}]}"#
        #expect(try ClaudeAPIClient.weeklyWindow(Data(body.utf8), fetchedAt: now)?.utilization == 40.6)
        let brokenList = #"{"limits":{"not":"a list"},"seven_day":{"utilization":40.0,"resets_at":"2027-01-15T12:00:00Z"}}"#
        #expect(try ClaudeAPIClient.weeklyWindow(Data(brokenList.utf8), fetchedAt: now)?.utilization == 40)
    }

    @Test func percentOutsideTheRangeFallsThrough() throws {
        let body = #"{"seven_day":{"utilization":40.0,"resets_at":"2027-01-15T12:00:00Z"},"limits":[{"kind":"weekly_all","percent_precise":-3,"resets_at":"2027-01-16T12:00:00Z"}]}"#
        #expect(try ClaudeAPIClient.weeklyWindow(Data(body.utf8), fetchedAt: now)?.utilization == 40)
        let neither = #"{"seven_day":{"utilization":140.0,"resets_at":"2027-01-15T12:00:00Z"}}"#
        #expect(throws: UsageClientError.noWeeklyLimit) { try ClaudeAPIClient.weeklyWindow(Data(neither.utf8), fetchedAt: now) }
    }

    @Test func usedWeekWithoutResetIsNotGuessed() async {
        await #expect(throws: UsageClientError.noWeeklyLimit) {
            try await makeClient(body: #"{"seven_day":{"utilization":12.0,"resets_at":null}}"#).fetchWeekly()
        }
    }

    @Test func parsesEveryOffsetForm() {
        let expected = Date(timeIntervalSince1970: 1_800_000_000)  // 2027-01-15T08:00:00Z
        #expect(ClaudeAPIClient.iso8601("2027-01-15T08:00:00Z") == expected)
        #expect(ClaudeAPIClient.iso8601("2027-01-15T08:00:00+00:00") == expected)
        #expect(ClaudeAPIClient.iso8601("2027-01-15T08:00:00+0000") == expected)
        #expect(ClaudeAPIClient.iso8601("2027-01-15T11:00:00.5+0300") == expected.addingTimeInterval(0.5))
        #expect(ClaudeAPIClient.iso8601("2027-01-15 08:00:00") == nil)
    }
}

@Suite struct ClaudeCredentialsSourceTests {
    let missingService = "aipacebar-tests-\(UUID().uuidString)"

    func tempFile(_ contents: String?) throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("creds-\(UUID().uuidString).json")
        if let contents { try Data(contents.utf8).write(to: url) }
        return url
    }

    @Test func picksTokenThatExpiresLast() {
        // A stale Keychain item (seen in the wild: account "root", expired months ago)
        // must not shadow the live one.
        let now = Date(timeIntervalSince1970: 5_000)
        let stale = OAuthCredentials(accessToken: "stale", expiresAt: Date(timeIntervalSince1970: 1_000))
        let fresh = OAuthCredentials(accessToken: "fresh", expiresAt: Date(timeIntervalSince1970: 9_000))
        #expect(ClaudeCredentialsSource.freshest([stale, fresh, stale], now: now)?.accessToken == "fresh")
        #expect(ClaudeCredentialsSource.freshest([], now: now) == nil)
    }

    @Test func undatedTokenOnlyWhenNoDatedOneIsValid() {
        // An old login written without an expiry must not win over the live token.
        let now = Date(timeIntervalSince1970: 5_000)
        let stale = OAuthCredentials(accessToken: "stale", expiresAt: Date(timeIntervalSince1970: 1_000))
        let fresh = OAuthCredentials(accessToken: "fresh", expiresAt: Date(timeIntervalSince1970: 9_000))
        let open = OAuthCredentials(accessToken: "open", expiresAt: nil)
        #expect(ClaudeCredentialsSource.freshest([open, fresh], now: now)?.accessToken == "fresh")
        #expect(ClaudeCredentialsSource.freshest([stale, open], now: now)?.accessToken == "open")
        // Nothing valid: the expired one, so the user hears that the sign-in expired.
        #expect(ClaudeCredentialsSource.freshest([stale], now: now)?.accessToken == "stale")
    }

    @Test func readsCredentialsFile() async throws {
        let file = try tempFile(#"{"claudeAiOauth":{"accessToken":"from-file","expiresAt":99999999999999}}"#)
        defer { try? FileManager.default.removeItem(at: file) }
        let source = ClaudeCredentialsSource(keychainService: missingService, accounts: ["nobody", nil], fallbackFile: file)
        #expect(try await source.load().accessToken == "from-file")
    }

    @Test func nothingFound() async throws {
        let source = ClaudeCredentialsSource(keychainService: missingService, fallbackFile: try tempFile(nil))
        await #expect(throws: UsageClientError.claudeAPITokenMissing) { try await source.load() }
    }
}

@Suite struct BoundedProcessTests {
    func process(_ path: String, _ arguments: [String]) -> Process {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: path)
        process.arguments = arguments
        return process
    }

    @Test func returnsOutputOfASuccessfulRun() async {
        let data = await BoundedProcess(process("/bin/echo", ["hi"])).output(timeout: 10)
        #expect(data.map { String(decoding: $0, as: UTF8.self) } == "hi\n")
    }

    @Test func failedRunGivesNothing() async {
        #expect(await BoundedProcess(process("/usr/bin/false", [])).output(timeout: 10) == nil)
    }

    @Test func stopsAHangingRun() async {
        // `security` waiting on an unanswered Keychain prompt looks like this.
        let started = Date()
        #expect(await BoundedProcess(process("/bin/sleep", ["30"])).output(timeout: 0.2) == nil)
        #expect(Date().timeIntervalSince(started) < 10)
    }

    @Test func stopsWhenCancelled() async {
        let started = Date()
        let task = Task { await BoundedProcess(process("/bin/sleep", ["30"])).output(timeout: 60) }
        try? await Task.sleep(nanoseconds: 200_000_000)
        task.cancel()
        #expect(await task.value == nil)
        #expect(Date().timeIntervalSince(started) < 10)
    }
}

@Suite struct ClaudeLiveClientTests {
    let live = LimitWindow(utilization: 87, resetsAt: Date(timeIntervalSince1970: 2_000), updatedAt: Date(timeIntervalSince1970: 1_500))
    let snapshot = LimitWindow(utilization: 49, resetsAt: Date(timeIntervalSince1970: 2_000), updatedAt: Date(timeIntervalSince1970: 100))

    @Test func prefersTheLiveLimit() async throws {
        let client = ClaudeLiveClient(api: StubProvider(result: .success(live)), snapshot: StubProvider(result: .success(snapshot)))
        #expect(try await client.fetchWeekly() == live)
    }

    @Test func offersTheSnapshotWithTheAPIErrorWhenTheAPIFails() async throws {
        let client = ClaudeLiveClient(api: StubProvider(result: .failure(UsageClientError.claudeAPI(500))),
                                      snapshot: StubProvider(result: .success(snapshot)))
        do {
            _ = try await client.fetchWeekly()
            Issue.record("expected a fallback")
        } catch let fallback as FallbackWindow {
            #expect(fallback.window == snapshot)
            #expect(fallback.cause as? UsageClientError == .claudeAPI(500))
        }
    }

    @Test func olderFallbackDoesNotReplaceNewerNumbers() {
        let now = Date(timeIntervalSince1970: 1_600)
        #expect(!snapshot.mayReplace(live, at: now))
        #expect(live.mayReplace(snapshot, at: now))
        #expect(snapshot.mayReplace(nil, at: now))
        #expect(!LimitWindow(utilization: 1, resetsAt: live.resetsAt).mayReplace(live, at: now))
    }

    @Test func fallbackAfterTheShownWeekEnded() {
        let afterReset = Date(timeIntervalSince1970: 2_100)
        let nextWeek = LimitWindow(utilization: 3, resetsAt: Date(timeIntervalSince1970: 600_000), updatedAt: Date(timeIntervalSince1970: 50))
        // Any data for the new week beats numbers of an ended one, however old they are.
        #expect(nextWeek.mayReplace(live, at: afterReset))
        // An ended week never replaces anything: it would blank the display.
        #expect(!snapshot.mayReplace(live, at: afterReset))
        #expect(!snapshot.mayReplace(nil, at: afterReset))
    }

    @Test func undatedShownDataIsAlwaysReplaced() {
        // Otherwise a snapshot whose file date couldn't be read would freeze the pill.
        let undated = LimitWindow(utilization: 10, resetsAt: live.resetsAt)
        let now = Date(timeIntervalSince1970: 1_600)
        #expect(undated.mayReplace(undated, at: now))
        #expect(snapshot.mayReplace(undated, at: now))
    }

    @Test func reportsTheAPIErrorWhenBothFail() async {
        let client = ClaudeLiveClient(api: StubProvider(result: .failure(UsageClientError.claudeAPIUnauthorized)),
                                      snapshot: StubProvider(result: .failure(UsageClientError.claudeSnapshotMissing)))
        await #expect(throws: UsageClientError.claudeAPIUnauthorized) { try await client.fetchWeekly() }
    }
}

@Suite struct StaleDataTests {
    let now = Date(timeIntervalSince1970: 1_000_000)

    @Test func dataOlderThanThreeHoursIsStale() {
        let window = { (age: TimeInterval) in
            LimitWindow(utilization: 1, resetsAt: self.now.addingTimeInterval(86400), updatedAt: self.now.addingTimeInterval(-age))
        }
        #expect(!window(2 * 3600).isStale(at: now))
        #expect(window(3 * 3600 + 1).isStale(at: now))
        #expect(!LimitWindow(utilization: 1, resetsAt: now.addingTimeInterval(86400)).isStale(at: now))
    }

    @Test func staleWarningNamesTheDateAndTheFix() {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        let updated = calendar.date(from: DateComponents(year: 2026, month: 12, day: 1, hour: 8, minute: 38))!
        let ru = Formatting.staleWarning(updatedAt: updated, calendar: calendar, language: .russian)
        #expect(ru.contains("1 дек") && ru.contains("08:38") && ru.contains("claude"))
        #expect(Formatting.staleWarning(updatedAt: updated, calendar: calendar, language: .english).contains("Dec"))
    }
}
