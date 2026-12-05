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
    private struct Config: Decodable {
        let baseURL: URL
        let writerKey: String
    }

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

    var isConfigured: Bool { config != nil }

    private var config: Config? {
        // The Mac writer and service run on the same machine. Never send the writer credential
        // over the LAN. The iPhone uses a separate reader key.
        guard let directory = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first,
              let data = try? Data(contentsOf: directory.appendingPathComponent("AIPacebar/phone-sync.json")),
              let config = try? JSONDecoder().decode(Config.self, from: data),
              config.baseURL.scheme == "http",
              config.baseURL.host == "127.0.0.1",
              config.baseURL.user == nil, config.baseURL.password == nil,
              config.baseURL.path.isEmpty || config.baseURL.path == "/",
              config.baseURL.query == nil, config.baseURL.fragment == nil,
              config.writerKey.utf8.count >= 32 else { return nil }
        return config
    }

    func publish(_ reading: PhoneSyncReading) {
        guard let config else { return }
        let encoder = JSONEncoder()
        // Preserve order if a manual refresh overlaps the regular timer in the same second.
        encoder.dateEncodingStrategy = .custom { date, encoder in
            let timestamp = ISO8601DateFormatter()
            timestamp.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
            var value = encoder.singleValueContainer()
            try value.encode(timestamp.string(from: date))
        }
        guard let body = try? encoder.encode(reading) else { return }
        var request = URLRequest(url: config.baseURL.appendingPathComponent("v1/snapshot"), timeoutInterval: 8)
        request.httpMethod = "PUT"
        request.httpBody = body
        request.setValue("Bearer \(config.writerKey)", forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        uploads[reading.provider]?.cancel()
        uploads[reading.provider] = Task {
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

    func publishDisplay(_ settings: PillDisplaySettings) {
        guard isConfigured else { return }
        pendingDisplay = settings
        guard displayUpload == nil else { return }
        // Send changes in order: a slow request must not overwrite more recent settings.
        displayUpload = Task {
            defer { displayUpload = nil }
            while let next = pendingDisplay {
                pendingDisplay = nil
                guard let config, let body = try? JSONEncoder().encode(next) else { continue }
                var request = URLRequest(url: config.baseURL.appendingPathComponent("v1/display"), timeoutInterval: 8)
                request.httpMethod = "PUT"
                request.httpBody = body
                request.setValue("Bearer \(config.writerKey)", forHTTPHeaderField: "Authorization")
                request.setValue("application/json", forHTTPHeaderField: "Content-Type")
                do {
                    let (_, response) = try await session.data(for: request)
                    if let http = response as? HTTPURLResponse, http.statusCode != 200 {
                        log.warning("Phone display sync returned HTTP \(http.statusCode, privacy: .public)")
                    }
                } catch {
                    log.warning("Phone display sync is unavailable")
                }
            }
        }
    }
}
