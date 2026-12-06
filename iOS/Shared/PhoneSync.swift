import Foundation
import os

enum UsageSource: String, CaseIterable, Codable {
    case claude, codex

    var title: String { self == .claude ? "Claude" : "Codex" }
}

struct Reading: Codable {
    var provider: UsageSource? = nil
    let usedPercent: Double
    let resetAt: Date
    let observedAt: Date

    var staleAt: Date { observedAt.addingTimeInterval(20 * 60) }
    var source: UsageSource { provider ?? .codex }

    enum CodingKeys: String, CodingKey {
        case provider
        case usedPercent = "used_percent"
        case resetAt = "reset_at"
        case observedAt = "observed_at"
    }
}

struct Readings: Codable {
    var items: [Reading] = []
    var display: DisplayState?

    subscript(_ source: UsageSource) -> Reading? { items.first { $0.source == source } }

    func hasDisplayChanges(from old: Readings) -> Bool {
        display?.settings.schedule != old.display?.settings.schedule
            || display?.settings.timeZone != old.display?.settings.timeZone
            || UsageSource.allCases.contains { source in
            self[source]?.usedPercent != old[source]?.usedPercent || self[source]?.resetAt != old[source]?.resetAt
        }
    }
}

enum PhoneProviders {
    private static let storageKey = "phone.visibleProviders"

    static func load(from defaults: UserDefaults) -> [UsageSource] {
        guard let saved = defaults.stringArray(forKey: storageKey) else { return UsageSource.allCases }
        return UsageSource.allCases.filter { saved.contains($0.rawValue) }
    }

    static func save(_ providers: Set<UsageSource>, to defaults: UserDefaults) {
        defaults.set(UsageSource.allCases.filter(providers.contains).map(\.rawValue), forKey: storageKey)
    }
}

struct DisplayState: Codable {
    let settings: PillDisplaySettings
    let updatedAt: Date

    enum CodingKeys: String, CodingKey {
        case settings
        case updatedAt = "updated_at"
    }
}

private struct PhoneViewResponse: Decodable {
    let readings: [Reading]
    let display: DisplayState?
}

enum PhoneSync {
    struct Config: Codable, Equatable {
        let url: URL
        let readerKey: String
        let installation: UUID
    }

    struct Registration: Codable, Equatable {
        let token: String?
    }

    enum Failure: Error { case settings, server, unauthorized }

    private final class NoRedirect: NSObject, URLSessionTaskDelegate {
        func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                        newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) {
            completionHandler(nil)
        }
    }

    private static let logger = Logger(subsystem: "dev.oleg.aipacebar.phone", category: "sync")
    private static var shared: UserDefaults? { UserDefaults(suiteName: "group.dev.oleg.aipacebar.phone") }
    private static let session = URLSession(configuration: .ephemeral, delegate: NoRedirect(), delegateQueue: nil)
    private static let cloud = URL(string: "https://aipacebar.olegb.dev")!

    static var config: Config? { load(Config.self, "config") }
    static var isCloudPaired: Bool { config?.url == cloud }
    static var isDemo: Bool { shared?.bool(forKey: "demoMode") == true }
    static var visibleProviders: [UsageSource] {
        shared.map(PhoneProviders.load(from:)) ?? UsageSource.allCases
    }

    static func saveVisibleProviders(_ providers: Set<UsageSource>) {
        if let shared { PhoneProviders.save(providers, to: shared) }
    }
    static var cached: Readings { isDemo ? demoReadings() : liveCache }
    private static var liveCache: Readings {
        if let readings = load(Readings.self, "readings") { return readings }
        return .init(items: load(Reading.self, "lastReading").map { [$0] } ?? [])
    }
    private static var pending: Registration? { load(Registration.self, "registration") }

    private static func load<T: Decodable>(_ type: T.Type, _ key: String) -> T? {
        guard let data = shared?.data(forKey: key) else { return nil }
        return try? JSONDecoder().decode(type, from: data)
    }

    private static func save<T: Encodable>(_ value: T, _ key: String) {
        if let data = try? JSONEncoder().encode(value) { shared?.set(data, forKey: key) }
    }

    static func configure(url: String, readerKey: String) throws {
        let cleanedKey = readerKey.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let endpoint = URL(string: url.trimmingCharacters(in: .whitespacesAndNewlines)),
              let host = endpoint.host?.lowercased(),
              endpoint.user == nil, endpoint.password == nil, endpoint.query == nil, endpoint.fragment == nil,
              endpoint.path.isEmpty || endpoint.path == "/",
              endpoint.scheme == "https" || (endpoint.scheme == "http" && localHost(host)),
              cleanedKey.utf8.count >= 32, !cleanedKey.contains(where: \.isWhitespace),
              shared != nil else { throw Failure.settings }
        if config?.url != endpoint || config?.readerKey != cleanedKey {
            clearReadings()
            shared?.removeObject(forKey: "registered")
        }
        save(Config(url: endpoint, readerKey: cleanedKey, installation: config?.installation ?? UUID()), "config")
        shared?.set(false, forKey: "demoMode")
    }

    static func setDemo(_ enabled: Bool) { shared?.set(enabled, forKey: "demoMode") }

    static func pairCloud(code: String) async throws {
        struct Code: Encodable { let code: String }
        struct Credentials: Decodable { let reader_key: String; let installation: UUID }
        let code = code.trimmingCharacters(in: .whitespacesAndNewlines)
        guard code.range(of: "^p_[A-Za-z0-9_-]{43}$", options: .regularExpression) != nil,
              let shared else { throw Failure.settings }
        var request = URLRequest(url: cloud.appendingPathComponent("v1/pairing/redeem"), timeoutInterval: 12)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONEncoder().encode(Code(code: code))
        let (data, response) = try await session.data(for: request)
        let status = (response as? HTTPURLResponse)?.statusCode
        if status == 401 { throw Failure.unauthorized }
        guard status == 201 else { throw Failure.server }
        let issued = try JSONDecoder().decode(Credentials.self, from: data)
        guard issued.reader_key.range(of: "^r_[A-Za-z0-9_-]{43}$", options: .regularExpression) != nil else {
            throw Failure.server
        }
        clearReadings()
        shared.removeObject(forKey: "registered")
        save(Config(url: cloud, readerKey: issued.reader_key, installation: issued.installation), "config")
        shared.set(false, forKey: "demoMode")
    }

    private static func clearReadings() {
        shared?.removeObject(forKey: "lastReading")
        shared?.removeObject(forKey: "readings")
    }

    private static func demoReadings() -> Readings {
        let now = Date()
        let reset = now.addingTimeInterval(86_400)
        return .init(items: [
            .init(provider: .claude, usedPercent: 78.57, resetAt: reset, observedAt: now),
            .init(provider: .codex, usedPercent: 48.57, resetAt: reset, observedAt: now),
        ])
    }

    private static func localHost(_ host: String) -> Bool {
        if host.hasSuffix(".local") || host == "localhost" { return true }
        let bytes = host.split(separator: ".").compactMap { UInt8($0) }
        guard bytes.count == 4, host.split(separator: ".").count == 4 else { return false }
        return bytes[0] == 10 || bytes[0] == 127 || (bytes[0] == 192 && bytes[1] == 168)
            || (bytes[0] == 172 && (16...31).contains(bytes[1]))
    }

    private static func request(_ config: Config, path: String) -> URLRequest {
        var request = URLRequest(url: config.url.appendingPathComponent(path),
                                 cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 5)
        request.setValue("Bearer \(config.readerKey)", forHTTPHeaderField: "Authorization")
        return request
    }

    static func recordPushToken(_ token: Data?) {
        save(Registration(token: token?.map { String(format: "%02x", $0) }.joined()), "registration")
    }

    static func registerIfNeeded() async {
        guard !isDemo, let config, let registration = pending,
              load(Registration.self, "registered") != registration else { return }
        var upload = request(config, path: "v1/widgets/\(config.installation.uuidString)")
        upload.httpMethod = "PUT"
        upload.setValue("application/json", forHTTPHeaderField: "Content-Type")
        upload.httpBody = try? JSONEncoder().encode(registration)
        if let (_, response) = try? await session.data(for: upload),
           (response as? HTTPURLResponse)?.statusCode == 204,
           self.config == config, !isDemo, pending == registration {
            save(registration, "registered")
            logger.info("Widget registration synchronized")
        }
    }

    static func latest() async throws -> Readings {
        if isDemo { return demoReadings() }
        guard let config else { throw Failure.settings }
        let (data, response) = try await session.data(for: request(config, path: "v1/view"))
        guard self.config == config, !isDemo else { return cached }
        let code = try status(response)
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .custom { decoder in
            let value = try decoder.singleValueContainer().decode(String.self)
            let format = ISO8601DateFormatter()
            format.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
            if let date = format.date(from: value) { return date }
            format.formatOptions = [.withInternetDateTime]
            guard let date = format.date(from: value) else { throw Failure.server }
            return date
        }
        let incoming: [Reading]
        let incomingDisplay: DisplayState?
        switch code {
        case 200:
            let view = try decoder.decode(PhoneViewResponse.self, from: data)
            incoming = view.readings
            incomingDisplay = view.display
        case 404:
            // Older gateways may provide only readings (or just the Codex reading).
            let (snapshots, snapshotsResponse) = try await session.data(for: request(config, path: "v1/snapshots"))
            guard self.config == config, !isDemo else { return cached }
            switch try status(snapshotsResponse) {
            case 200: incoming = try decoder.decode([Reading].self, from: snapshots)
            case 404:
                let (legacy, legacyResponse) = try await session.data(for: request(config, path: "v1/snapshot"))
                guard self.config == config, !isDemo else { return cached }
                switch try status(legacyResponse) {
                case 200: incoming = [try decoder.decode(Reading.self, from: legacy)]
                case 404: incoming = []
                default: throw Failure.server
                }
            default: throw Failure.server
            }
            incomingDisplay = nil
        default: throw Failure.server
        }
        guard self.config == config, !isDemo else { return cached }
        let previous = liveCache
        let display: DisplayState?
        if let old = previous.display, old.updatedAt > (incomingDisplay?.updatedAt ?? .distantPast) {
            display = old
        } else {
            display = incomingDisplay
        }
        let result = Readings(items: UsageSource.allCases.compactMap { source in
            guard let new = incoming.first(where: { $0.source == source }) else { return nil }
            if let old = previous[source], old.observedAt > new.observedAt { return old }
            return new
        }, display: display)
        save(result, "readings")
        shared?.removeObject(forKey: "lastReading")
        logger.info("Widget snapshot fetched")
        return result
    }

    private static func status(_ response: URLResponse) throws -> Int {
        guard let code = (response as? HTTPURLResponse)?.statusCode else { throw Failure.server }
        if code == 401 {
            clearReadings()
            throw Failure.unauthorized
        }
        return code
    }
}
