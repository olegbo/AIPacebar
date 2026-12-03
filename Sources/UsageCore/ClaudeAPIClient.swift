import Foundation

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
    func load() throws -> OAuthCredentials
}

/// Reads Claude Code's sign-in from the Keychain and ~/.claude/.credentials.json. The Keychain
/// can hold several items for the service (a months-old one under account "root" next to the
/// live one under the user's name), so every source is read and the longest-valid token wins.
public struct ClaudeCredentialsSource: CredentialsSource {
    private let keychainService: String
    /// Accounts to try; nil means the first item of the service, whatever its account.
    private let accounts: [String?]
    private let fallbackFile: URL

    public init(keychainService: String = "Claude Code-credentials",
                accounts: [String?] = [NSUserName(), nil],
                fallbackFile: URL = FileManager.default.homeDirectoryForCurrentUser
                    .appendingPathComponent(".claude/.credentials.json")) {
        self.keychainService = keychainService
        self.accounts = accounts
        self.fallbackFile = fallbackFile
    }

    public func load() throws -> OAuthCredentials {
        let blobs = accounts.map(readKeychain) + [try? Data(contentsOf: fallbackFile)]
        let candidates = blobs.compactMap { $0.flatMap { try? OAuthCredentials.parse($0) } }
        guard let best = Self.freshest(candidates) else { throw UsageClientError.claudeAPITokenMissing }
        return best
    }

    /// A token without an expiry date counts as never expiring.
    static func freshest(_ candidates: [OAuthCredentials]) -> OAuthCredentials? {
        candidates.max { ($0.expiresAt ?? .distantFuture) < ($1.expiresAt ?? .distantFuture) }
    }

    /// Goes through /usr/bin/security so an "Always Allow" grant survives app rebuilds.
    private func readKeychain(account: String?) -> Data? {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/security")
        process.arguments = ["find-generic-password", "-s", keychainService] + (account.map { ["-a", $0] } ?? []) + ["-w"]
        let output = Pipe()
        process.standardOutput = output
        process.standardError = FileHandle.nullDevice
        do {
            try process.run()
        } catch {
            return nil
        }
        let data = output.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        return process.terminationStatus == 0 ? data : nil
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

    public func fetchWeekly() async throws -> LimitWindow {
        let token = try credentials.load()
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

    /// `seven_day` of the response; a window with missing fields counts as absent.
    static func weeklyWindow(_ data: Data, fetchedAt: Date) throws -> LimitWindow? {
        struct Raw: Decodable {
            struct Window: Decodable {
                let utilization: Double?
                let resets_at: String?
            }
            let seven_day: Window?
        }
        guard let window = try JSONDecoder().decode(Raw.self, from: data).seven_day,
              let utilization = window.utilization, let resetsAt = window.resets_at else { return nil }
        guard let date = iso8601(resetsAt) else { throw UsageClientError.noWeeklyLimit }
        return LimitWindow(utilization: utilization, resetsAt: date, updatedAt: fetchedAt)
    }

    private static let datePattern = try! NSRegularExpression(
        pattern: #"^(\d{4}-\d{2}-\d{2}T\d{2}:\d{2}:\d{2})(\.\d+)?(Z|[+-]\d{2}:?\d{2})$"#)

    /// ISO 8601 with fractional seconds of any precision (the API sends microseconds,
    /// which ISO8601DateFormatter rejects).
    static func iso8601(_ string: String) -> Date? {
        guard let match = datePattern.firstMatch(in: string, range: NSRange(string.startIndex..., in: string)),
              let base = Range(match.range(at: 1), in: string),
              let zone = Range(match.range(at: 3), in: string) else { return nil }
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime]
        guard let date = formatter.date(from: String(string[base]) + String(string[zone])) else { return nil }
        guard let fractionRange = Range(match.range(at: 2), in: string),
              let fraction = Double("0" + string[fractionRange]) else { return date }
        return date.addingTimeInterval(fraction)
    }
}

/// Claude for the GitHub edition: the live API first, the status line snapshot when the API is
/// unavailable (no sign-in, expired token, offline). The snapshot carries its own date, so an
/// old one is shown as outdated rather than as current.
public struct ClaudeLiveClient: UsageProvider {
    public let provider = ProviderID.claude
    private let api: UsageProvider
    private let snapshot: UsageProvider

    public init(api: UsageProvider = ClaudeAPIClient(), snapshot: UsageProvider = ClaudeUsageClient()) {
        self.api = api
        self.snapshot = snapshot
    }

    public func fetchWeekly() async throws -> LimitWindow {
        do {
            return try await api.fetchWeekly()
        } catch {
            if error is CancellationError { throw error }
            // The API error says what to fix; the snapshot's own error would only add noise.
            guard let window = try? await snapshot.fetchWeekly() else { throw error }
            return window
        }
    }
}
