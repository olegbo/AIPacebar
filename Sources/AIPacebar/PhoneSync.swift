import Foundation
import UsageCore

struct PhoneSyncReading: Encodable {
    let provider: ProviderID
    let usedPercent: Double
    let resetAt: Date
    let observedAt: Date

    enum CodingKeys: String, CodingKey {
        case provider
        case usedPercent = "used_percent"
        case resetAt = "reset_at"
        case observedAt = "observed_at"
    }

    func encode(to encoder: Encoder) throws {
        var data = encoder.container(keyedBy: CodingKeys.self)
        try data.encode(provider.rawValue, forKey: .provider)
        try data.encode(usedPercent, forKey: .usedPercent)
        try data.encode(resetAt, forKey: .resetAt)
        try data.encode(observedAt, forKey: .observedAt)
    }
}

@MainActor
final class PhoneSyncPublisher {
    private struct Config: Codable {
        let baseURL: URL
        let writerKey: String
    }
    private struct Account: Decodable { let writer_key: String }
    private struct Pairing: Decodable { let code: String }
    private static let cloud = URL(string: "https://aipacebar.olegb.dev")!

    private final class NoRedirect: NSObject, URLSessionTaskDelegate {
        func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                        newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) {
            completionHandler(nil)
        }
    }

    private let session = URLSession(configuration: .ephemeral, delegate: NoRedirect(), delegateQueue: nil)
    private var uploads: [ProviderID: Task<Void, Never>] = [:]
    private var pendingDisplay: PillDisplaySettings?
    private var displayUpload: Task<Void, Never>?

    var isConfigured: Bool { !configs.isEmpty }

    private var directory: URL? {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first?
            .appendingPathComponent("AIPacebar", isDirectory: true)
    }

    private var cloudConfig: Config? { loadConfig("cloud-sync.json", cloud: true) }
    var isCloudConfigured: Bool { cloudConfig != nil }
    private var configs: [Config] { [loadConfig("phone-sync.json", cloud: false), cloudConfig].compactMap { $0 } }

    private func loadConfig(_ filename: String, cloud: Bool) -> Config? {
        guard let directory,
              let data = try? Data(contentsOf: directory.appendingPathComponent(filename)),
              let config = try? JSONDecoder().decode(Config.self, from: data),
              cloud ? config.baseURL == Self.cloud : (config.baseURL.scheme == "http" && config.baseURL.host == "127.0.0.1"),
              config.baseURL.user == nil, config.baseURL.password == nil,
              config.baseURL.path.isEmpty || config.baseURL.path == "/",
              config.baseURL.query == nil, config.baseURL.fragment == nil,
              config.writerKey.utf8.count >= 32 else { return nil }
        return config
    }

    func cloudPairingCode() async throws -> String {
        let config: Config
        if let cloudConfig {
            config = cloudConfig
        } else {
            let account: Account = try await cloudRequest("v1/cloud/accounts", method: "POST", key: nil, status: 201)
            guard let directory else { throw URLError(.cannotCreateFile) }
            config = Config(baseURL: Self.cloud, writerKey: account.writer_key)
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            let url = directory.appendingPathComponent("cloud-sync.json")
            let data = try JSONEncoder().encode(config)
            guard FileManager.default.createFile(atPath: url.path, contents: data,
                                                attributes: [.posixPermissions: 0o600]) else {
                throw URLError(.cannotCreateFile)
            }
        }
        let pairing: Pairing = try await cloudRequest("v1/pairing/start", method: "POST",
                                                      key: config.writerKey, status: 201)
        return pairing.code
    }

    func deleteCloudAccount() async throws {
        guard let config = cloudConfig, let directory else { return }
        var request = URLRequest(url: Self.cloud.appendingPathComponent("v1/cloud/account"), timeoutInterval: 12)
        request.httpMethod = "DELETE"
        request.setValue("Bearer \(config.writerKey)", forHTTPHeaderField: "Authorization")
        let (_, response) = try await session.data(for: request)
        guard let status = (response as? HTTPURLResponse)?.statusCode, [204, 401].contains(status) else {
            throw URLError(.badServerResponse)
        }
        try FileManager.default.removeItem(at: directory.appendingPathComponent("cloud-sync.json"))
    }

    private func cloudRequest<T: Decodable>(_ path: String, method: String, key: String?, status: Int) async throws -> T {
        var request = URLRequest(url: Self.cloud.appendingPathComponent(path), timeoutInterval: 12)
        request.httpMethod = method
        if let key { request.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization") }
        let (data, response) = try await session.data(for: request)
        guard (response as? HTTPURLResponse)?.statusCode == status else { throw URLError(.badServerResponse) }
        return try JSONDecoder().decode(T.self, from: data)
    }

    func publish(_ reading: PhoneSyncReading) {
        let targets = configs
        guard !targets.isEmpty else { return }
        let encoder = JSONEncoder()
        // Preserve order if a manual refresh overlaps the regular timer in the same second.
        encoder.dateEncodingStrategy = .custom { date, encoder in
            let timestamp = ISO8601DateFormatter()
            timestamp.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
            var value = encoder.singleValueContainer()
            try value.encode(timestamp.string(from: date))
        }
        guard let body = try? encoder.encode(reading) else { return }
        uploads[reading.provider]?.cancel()
        uploads[reading.provider] = Task {
            await send(body, to: targets, path: "v1/snapshot")
        }
    }

    func publishDisplay(_ settings: PillDisplaySettings) {
        guard isConfigured else { return }
        pendingDisplay = settings
        guard displayUpload == nil else { return }
        // Send changes in order: a slow request must not overwrite more recent settings.
        displayUpload = Task {
            defer { displayUpload = nil }
            while let next = pendingDisplay {
                pendingDisplay = nil
                guard let body = try? JSONEncoder().encode(next) else { continue }
                await send(body, to: configs, path: "v1/display")
            }
        }
    }

    private func send(_ body: Data, to targets: [Config], path: String) async {
        let session = self.session
        await withTaskGroup(of: Void.self) { group in
            for config in targets {
                group.addTask {
                    guard !Task.isCancelled else { return }
                    var request = URLRequest(url: config.baseURL.appendingPathComponent(path), timeoutInterval: 8)
                    request.httpMethod = "PUT"
                    request.httpBody = body
                    request.setValue("Bearer \(config.writerKey)", forHTTPHeaderField: "Authorization")
                    request.setValue("application/json", forHTTPHeaderField: "Content-Type")
                    do {
                        let (_, response) = try await session.data(for: request)
                        if let http = response as? HTTPURLResponse, http.statusCode != 200 {
                            log.warning("Phone sync returned HTTP \(http.statusCode, privacy: .public)")
                        }
                    } catch {
                        if !Task.isCancelled { log.warning("Phone sync is unavailable") }
                    }
                }
            }
        }
    }
}
