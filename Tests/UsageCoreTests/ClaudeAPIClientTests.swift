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
    func load() throws -> OAuthCredentials { try result.get() }
}

struct StubProvider: UsageProvider {
    let provider = ProviderID.claude
    var result: Result<LimitWindow, Error>
    func fetchWeekly() async throws -> LimitWindow { try result.get() }
}

@Suite(.serialized) struct ClaudeAPIClientTests {
    let now = Date(timeIntervalSince1970: 1_800_000_000)
    let weekly = #"{"five_hour":{"utilization":null,"resets_at":null},"seven_day":{"utilization":87.0,"resets_at":"2027-01-15T12:00:00.123456+00:00"}}"#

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
        #expect(window.utilization == 87)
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
        let stale = OAuthCredentials(accessToken: "stale", expiresAt: Date(timeIntervalSince1970: 1_000))
        let fresh = OAuthCredentials(accessToken: "fresh", expiresAt: Date(timeIntervalSince1970: 9_000))
        let open = OAuthCredentials(accessToken: "open", expiresAt: nil)
        #expect(ClaudeCredentialsSource.freshest([stale, fresh, stale])?.accessToken == "fresh")
        #expect(ClaudeCredentialsSource.freshest([fresh, open])?.accessToken == "open")
        #expect(ClaudeCredentialsSource.freshest([]) == nil)
    }

    @Test func readsCredentialsFile() throws {
        let file = try tempFile(#"{"claudeAiOauth":{"accessToken":"from-file","expiresAt":99999999999999}}"#)
        defer { try? FileManager.default.removeItem(at: file) }
        let source = ClaudeCredentialsSource(keychainService: missingService, accounts: ["nobody", nil], fallbackFile: file)
        #expect(try source.load().accessToken == "from-file")
    }

    @Test func nothingFound() throws {
        let source = ClaudeCredentialsSource(keychainService: missingService, fallbackFile: try tempFile(nil))
        #expect(throws: UsageClientError.claudeAPITokenMissing) { try source.load() }
    }
}

@Suite struct ClaudeLiveClientTests {
    let live = LimitWindow(utilization: 87, resetsAt: Date(timeIntervalSince1970: 2_000), updatedAt: Date(timeIntervalSince1970: 1_500))
    let snapshot = LimitWindow(utilization: 49, resetsAt: Date(timeIntervalSince1970: 2_000), updatedAt: Date(timeIntervalSince1970: 100))

    @Test func prefersTheLiveLimit() async throws {
        let client = ClaudeLiveClient(api: StubProvider(result: .success(live)), snapshot: StubProvider(result: .success(snapshot)))
        #expect(try await client.fetchWeekly() == live)
    }

    @Test func fallsBackToTheSnapshotWhenTheAPIFails() async throws {
        let client = ClaudeLiveClient(api: StubProvider(result: .failure(UsageClientError.claudeAPIUnauthorized)),
                                      snapshot: StubProvider(result: .success(snapshot)))
        #expect(try await client.fetchWeekly() == snapshot)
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
