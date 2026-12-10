import Foundation

#if !AIPACEBAR_PUBLIC_PREVIEW
/// Claude Code's OAuth sign-in, as stored in the Keychain item "Claude Code-credentials".
public struct OAuthCredentials: Equatable, Sendable {
    public let accessToken: String
    public let expiresAt: Date?

    public init(accessToken: String, expiresAt: Date?) {
        self.accessToken = accessToken
        self.expiresAt = expiresAt
    }

    static func parse(_ data: Data) throws -> OAuthCredentials {
        struct Raw: Decodable {
            struct OAuth: Decodable {
                let accessToken: String
                /// Milliseconds since 1970.
                let expiresAt: Double?
            }
            let claudeAiOauth: OAuth?
        }
        guard let oauth = try JSONDecoder().decode(Raw.self, from: data).claudeAiOauth,
              !oauth.accessToken.isEmpty else { throw UsageClientError.claudeAPITokenMissing }
        return OAuthCredentials(accessToken: oauth.accessToken,
                                expiresAt: oauth.expiresAt.map { Date(timeIntervalSince1970: $0 / 1000) })
    }
}

public protocol CredentialsSource: Sendable {
    func load() async throws -> OAuthCredentials
}

/// Reads Claude Code's sign-in from the Keychain and ~/.claude/.credentials.json. The Keychain
/// can hold several items for the service (a months-old one under account "root" next to the
/// live one under the user's name), so every source is read and the longest-valid token wins.
public struct ClaudeCredentialsSource: CredentialsSource {
    private let keychainService: String
    /// Accounts to try; nil means the first item of the service, whatever its account.
    private let accounts: [String?]
    private let fallbackFile: URL
    private let keychainTimeout: TimeInterval

    /// - Parameter keychainTimeout: how long all Keychain reads of one load may take together.
    ///   `security` waits on a password or access prompt for as long as nobody answers it (a
    ///   keychain locked after sleep, the first access request), and that wait must not stall
    ///   the fetch for good. One budget, not one per read: a prompt nobody answered for the
    ///   first account won't be answered for the second either.
    public init(keychainService: String = "Claude Code-credentials",
                accounts: [String?] = [NSUserName(), nil],
                fallbackFile: URL = FileManager.default.homeDirectoryForCurrentUser
                    .appendingPathComponent(".claude/.credentials.json"),
                keychainTimeout: TimeInterval = 60) {
        self.keychainService = keychainService
        self.accounts = accounts
        self.fallbackFile = fallbackFile
        self.keychainTimeout = keychainTimeout
    }

    public func load() async throws -> OAuthCredentials {
        var blobs: [Data?] = []
        let keychainDeadline = Date().addingTimeInterval(keychainTimeout)
        for account in accounts {
            try Task.checkCancellation()
            let remaining = keychainDeadline.timeIntervalSinceNow
            guard remaining > 0 else { break }
            blobs.append(await readKeychain(account: account, timeout: remaining))
        }
        try Task.checkCancellation()
        blobs.append(try? Data(contentsOf: fallbackFile))
        let candidates = blobs.compactMap { $0.flatMap { try? OAuthCredentials.parse($0) } }
        guard let best = Self.freshest(candidates, now: Date()) else { throw UsageClientError.claudeAPITokenMissing }
        return best
    }

    /// The valid token that expires last. A token without an expiry date is used only when no
    /// dated one is still valid: an old login written without a date must not shadow the live one.
    static func freshest(_ candidates: [OAuthCredentials], now: Date) -> OAuthCredentials? {
        let dated = candidates.compactMap { token in token.expiresAt.map { (token, $0) } }.max { $0.1 < $1.1 }
        if let dated, dated.1 > now { return dated.0 }
        return candidates.first { $0.expiresAt == nil } ?? dated?.0
    }

    /// Goes through /usr/bin/security so an "Always Allow" grant survives app rebuilds.
    private func readKeychain(account: String?, timeout: TimeInterval) async -> Data? {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/security")
        process.arguments = ["find-generic-password", "-s", keychainService] + (account.map { ["-a", $0] } ?? []) + ["-w"]
        return await BoundedProcess(process).output(timeout: timeout)
    }
}

/// Runs a short-lived tool on a Dispatch thread, not on the cooperative pool, and stops it once
/// it outlives `timeout` or the caller is cancelled.
final class BoundedProcess: @unchecked Sendable {
    private let process: Process
    private let lock = NSLock()
    private var started = false
    private var stopped = false

    init(_ process: Process) {
        self.process = process
    }

    /// Standard output of a run that exited with 0 on its own; nil otherwise.
    func output(timeout: TimeInterval) async -> Data? {
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = FileHandle.nullDevice
        return await withTaskCancellationHandler {
            await withCheckedContinuation { continuation in
                DispatchQueue.global(qos: .utility).async {
                    continuation.resume(returning: self.run(pipe: pipe, timeout: timeout))
                }
            }
        } onCancel: {
            self.stop()
        }
    }

    private func run(pipe: Pipe, timeout: TimeInterval) -> Data? {
        lock.lock()
        guard !stopped, (try? process.run()) != nil else {
            lock.unlock()
            return nil
        }
        started = true
        lock.unlock()
        DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + timeout) { [weak self] in self?.stop() }
        // Ends at EOF, which a stopped process reaches too.
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        lock.lock()
        let wasStopped = stopped
        stopped = true
        lock.unlock()
        return !wasStopped && process.terminationStatus == 0 ? data : nil
    }

    private func stop() {
        lock.lock()
        defer { lock.unlock() }
        guard !stopped else { return }
        stopped = true
        if started, process.isRunning { process.terminate() }
    }
}

/// The live weekly limit from Anthropic, the same numbers Claude Code's `/usage` shows. Unlike
/// the status line snapshot it stays current however Claude is used (desktop app, SDK, bb).
/// The endpoint is undocumented. The token is never refreshed here: that would rotate it and
/// sign Claude Code out.
public struct ClaudeAPIClient: UsageProvider {
    public let provider = ProviderID.claude
    private static let endpoint = URL(string: "https://api.anthropic.com/api/oauth/usage")!

    private let credentials: CredentialsSource
    private let session: URLSession
    private let now: @Sendable () -> Date

    public init(credentials: CredentialsSource = ClaudeCredentialsSource(), session: URLSession = .shared,
                now: @escaping @Sendable () -> Date = { Date() }) {
        self.credentials = credentials
        self.session = session
        self.now = now
    }

    public func fetchLimit() async throws -> LimitWindow {
        let token = try await credentials.load()
        if let expiresAt = token.expiresAt, expiresAt <= now() { throw UsageClientError.claudeAPIUnauthorized }

        var request = URLRequest(url: Self.endpoint, timeoutInterval: 20)
        request.setValue("Bearer \(token.accessToken)", forHTTPHeaderField: "Authorization")
        request.setValue("oauth-2025-04-20", forHTTPHeaderField: "anthropic-beta")
        request.setValue("aipacebar/1.0", forHTTPHeaderField: "User-Agent")

        let (data, response) = try await session.data(for: request)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        if status == 401 || status == 403 { throw UsageClientError.claudeAPIUnauthorized }
        guard (200..<300).contains(status) else { throw UsageClientError.claudeAPI(status) }

        guard let weekly = try Self.weeklyWindow(data, fetchedAt: now()) else { throw UsageClientError.noWeeklyLimit }
        return weekly
    }

    /// The account-wide weekly limit: `limits[kind=weekly_all]`, else `seven_day` (the older
    /// field, still sent next to it). The precise percent wins: the plain one is rounded to a
    /// whole number. nil when the response has neither; a window that has not started comes as
    /// a whole `null` (seen for `five_hour`), and what `seven_day` looks like right after a reset
    /// is not known yet, so that case still reads as "no weekly limit".
    static func weeklyWindow(_ data: Data, fetchedAt: Date) throws -> LimitWindow? {
        /// Lenient on purpose: the endpoint is undocumented and its dozens of fields change, so
        /// an entry or field that doesn't parse is skipped instead of failing the whole response.
        struct Raw: Decodable {
            struct Limit: Decodable {
                let kind: String?
                let percent: Double?
                let percent_precise: Double?
                let resets_at: String?
            }
            struct Window: Decodable {
                let utilization: Double?
                let utilization_precise: Double?
                let resets_at: String?
            }
            let limits: [Limit]
            let seven_day: Window?

            enum CodingKeys: String, CodingKey {
                case limits, seven_day
            }

            init(from decoder: Decoder) throws {
                let container = try decoder.container(keyedBy: CodingKeys.self)
                limits = (try? container.decodeIfPresent([Lenient<Limit>].self, forKey: .limits))?.compactMap(\.value) ?? []
                seven_day = try? container.decodeIfPresent(Window.self, forKey: .seven_day)
            }
        }
        let raw = try JSONDecoder().decode(Raw.self, from: data)
        var candidates: [(utilization: Double?, resetsAt: String?)] = []
        if let limit = raw.limits.first(where: { $0.kind == "weekly_all" }) {
            candidates.append((limit.percent_precise ?? limit.percent, limit.resets_at))
        }
        if let window = raw.seven_day {
            candidates.append((window.utilization_precise ?? window.utilization, window.resets_at))
        }
        guard !candidates.isEmpty else { return nil }
        for candidate in candidates {
            // The same range the snapshot is held to; anything else (a fraction, a new scale)
            // falls through to the next field.
            if let utilization = candidate.utilization, (0...100).contains(utilization),
               let resetsAt = candidate.resetsAt, let date = iso8601(resetsAt) {
                return LimitWindow(utilization: utilization, resetsAt: date, updatedAt: fetchedAt)
            }
        }
        throw UsageClientError.noWeeklyLimit
    }

    private static let datePattern = try! NSRegularExpression(
        pattern: #"^(\d{4}-\d{2}-\d{2}T\d{2}:\d{2}:\d{2})(\.\d+)?(Z|[+-]\d{2}:?\d{2})$"#)

    /// ISO 8601 with fractional seconds of any precision (the API sends microseconds,
    /// which ISO8601DateFormatter rejects).
    static func iso8601(_ string: String) -> Date? {
        guard let match = datePattern.firstMatch(in: string, range: NSRange(string.startIndex..., in: string)),
              let base = Range(match.range(at: 1), in: string),
              let zoneRange = Range(match.range(at: 3), in: string) else { return nil }
        var zone = String(string[zoneRange])
        // `.withInternetDateTime` wants the offset with a colon: +0000 becomes +00:00.
        if zone.count == 5 { zone.insert(":", at: zone.index(zone.startIndex, offsetBy: 3)) }
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime]
        guard let date = formatter.date(from: String(string[base]) + zone) else { return nil }
        guard let fractionRange = Range(match.range(at: 2), in: string),
              let fraction = Double("0" + string[fractionRange]) else { return date }
        return date.addingTimeInterval(fraction)
    }
}

/// Decodes to nil instead of failing, so one odd element doesn't sink the array around it.
private struct Lenient<Value: Decodable>: Decodable {
    let value: Value?

    init(from decoder: Decoder) throws {
        value = try? Value(from: decoder)
    }
}
#endif

/// A fetch that failed but has older numbers to offer: the caller shows `window` only if it is
/// newer than what is on screen, and reports `cause` either way.
public struct FallbackWindow: Error {
    public let window: LimitWindow
    public let cause: Error

    public init(window: LimitWindow, cause: Error) {
        self.window = window
        self.cause = cause
    }
}

#if !AIPACEBAR_PUBLIC_PREVIEW
/// Claude for local builds: the live API first, the status line snapshot when the API is
/// unavailable (no sign-in, expired token, offline). The snapshot carries its own date, so an
/// old one is shown as outdated rather than as current. It comes as a `FallbackWindow`, so a
/// single failed request can't replace newer API numbers with it or hide why the API failed.
public struct ClaudeLiveClient: UsageProvider {
    public let provider = ProviderID.claude
    private let api: UsageProvider
    private let snapshot: UsageProvider

    public init(api: UsageProvider = ClaudeAPIClient(), snapshot: UsageProvider = ClaudeUsageClient()) {
        self.api = api
        self.snapshot = snapshot
    }

    public func fetchLimit() async throws -> LimitWindow {
        do {
            return try await api.fetchLimit()
        } catch {
            if error is CancellationError { throw error }
            // The API error says what to fix; the snapshot's own error would only add noise.
            guard let window = try? await snapshot.fetchLimit() else { throw error }
            throw FallbackWindow(window: window, cause: error)
        }
    }
}
#endif
