import Foundation
import SQLite3

/// Both Cursor pills share one usage-summary request per refresh.
public actor CursorUsageSource {
    private static let endpoint = URL(string: "https://cursor.com/api/usage-summary")!
    private let readAccessToken: @Sendable () throws -> String
    private let session: URLSession
    private var inFlight: Task<Summary, Error>?

    public init(readAccessToken: @escaping @Sendable () throws -> String) {
        self.readAccessToken = readAccessToken
        let configuration = URLSessionConfiguration.ephemeral
        configuration.httpShouldSetCookies = false
        configuration.httpCookieStorage = nil
        configuration.urlCache = nil
        self.session = URLSession(configuration: configuration, delegate: NoRedirect(), delegateQueue: nil)
    }

    func limit(for provider: ProviderID) async throws -> LimitWindow {
        let summary: Summary
        if let inFlight {
            summary = try await inFlight.value
        } else {
            let request = Task { try await self.fetchSummary() }
            inFlight = request
            defer { inFlight = nil }
            summary = try await request.value
        }
        try Task.checkCancellation()
        return try summary.limit(for: provider, now: Date())
    }

    private func fetchSummary() async throws -> Summary {
        var request = URLRequest(url: Self.endpoint, timeoutInterval: 15)
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.setValue(try Self.cookieHeader(token: readAccessToken()), forHTTPHeaderField: "Cookie")
        let (data, response) = try await session.data(for: request)
        guard let response = response as? HTTPURLResponse else { throw URLError(.badServerResponse) }
        if response.statusCode == 401 || response.statusCode == 403 || (300..<400).contains(response.statusCode) {
            throw UsageClientError.cursorSignInRequired
        }
        guard response.statusCode == 200 else { throw UsageClientError.cursorHTTP(response.statusCode) }
        return try Self.decodeSummary(data)
    }

    static func decodeSummary(_ data: Data) throws -> Summary {
        do {
            return try JSONDecoder().decode(Summary.self, from: data)
        } catch {
            // Decoding errors may contain details from the response. Do not propagate them.
            throw UsageClientError.cursorLimitUnavailable
        }
    }

    static func cookieHeader(token: String) throws -> String {
        let segments = token.split(separator: ".", omittingEmptySubsequences: false)
        let basic = CharacterSet(charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789_-")
        guard segments.count == 3, segments.allSatisfy({ !$0.isEmpty && $0.unicodeScalars.allSatisfy(basic.contains) })
        else { throw UsageClientError.cursorSignInRequired }
        var encoded = String(segments[1]).replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
        encoded += String(repeating: "=", count: (4 - encoded.count % 4) % 4)
        let allowedID = basic.union(CharacterSet(charactersIn: "."))
        guard let data = Data(base64Encoded: encoded),
              let claims = try? JSONDecoder().decode(SessionClaims.self, from: data),
              let userID = claims.sub.split(separator: "|").last, userID.unicodeScalars.allSatisfy(allowedID.contains),
              claims.exp > Date().timeIntervalSince1970
        else { throw UsageClientError.cursorSignInRequired }
        return "WorkosCursorSessionToken=\(userID)%3A%3A\(token)"
    }

    private struct SessionClaims: Decodable {
        let sub: String
        let exp: Double
    }

    struct Summary: Decodable {
        struct Individual: Decodable {
            struct Plan: Decodable {
                let enabled: Bool?
                let limit: Double?
                let autoPercentUsed: Double?
                let apiPercentUsed: Double?
            }
            let plan: Plan?
        }
        let billingCycleStart: String?
        let billingCycleEnd: String?
        let isUnlimited: Bool?
        let individualUsage: Individual?

        func limit(for provider: ProviderID, now: Date) throws -> LimitWindow {
            guard provider.isCursor, isUnlimited != true, let plan = individualUsage?.plan,
                  plan.enabled != false, let cap = plan.limit, cap.isFinite, cap > 0,
                  let percent = provider == .cursorModels ? plan.autoPercentUsed : plan.apiPercentUsed,
                  percent.isFinite, percent >= 0,
                  let start = Self.isoDate(billingCycleStart), let end = Self.isoDate(billingCycleEnd),
                  start <= now, now < end else { throw UsageClientError.cursorLimitUnavailable }
            return LimitWindow(utilization: min(100, percent), resetsAt: end, updatedAt: now, startsAt: start)
        }

        private static func isoDate(_ value: String?) -> Date? {
            guard let value else { return nil }
            let formatter = ISO8601DateFormatter()
            formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
            if let parsed = formatter.date(from: value) { return parsed }
            formatter.formatOptions = [.withInternetDateTime]
            return formatter.date(from: value)
        }
    }

    private final class NoRedirect: NSObject, URLSessionTaskDelegate {
        func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                        newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) {
            completionHandler(nil)
        }
    }
}

public struct CursorUsageClient: UsageProvider {
    public let provider: ProviderID
    private let source: CursorUsageSource

    public init(provider: ProviderID, source: CursorUsageSource) {
        self.provider = provider
        self.source = source
    }

    public func fetchLimit() async throws -> LimitWindow { try await source.limit(for: provider) }
}

public enum CursorLocalSession {
    public static let databaseName = "state.vscdb"

    public static func folder(inHome home: URL) -> URL {
        home.appendingPathComponent("Library/Application Support/Cursor/User/globalStorage", isDirectory: true)
    }

    public static func readToken(in folder: URL) throws -> String {
        var database: OpaquePointer?
        defer { if let database { sqlite3_close(database) } }
        let file = folder.appendingPathComponent(databaseName)
        guard sqlite3_open_v2(file.path, &database, SQLITE_OPEN_READONLY, nil) == SQLITE_OK, let database else {
            throw UsageClientError.cursorSignInRequired
        }
        sqlite3_busy_timeout(database, 1000)
        var statement: OpaquePointer?
        defer { if let statement { sqlite3_finalize(statement) } }
        let sql = "SELECT value FROM ItemTable WHERE key = 'cursorAuth/accessToken' LIMIT 1"
        guard sqlite3_prepare_v2(database, sql, -1, &statement, nil) == SQLITE_OK, let statement,
              sqlite3_step(statement) == SQLITE_ROW, let value = sqlite3_column_text(statement, 0) else {
            throw UsageClientError.cursorSignInRequired
        }
        return String(cString: value)
    }
}
