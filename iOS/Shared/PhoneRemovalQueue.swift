import CryptoKit
import Foundation

// The app and WidgetKit run in different processes. One file per credential
// lets either process retry revocations without rewriting the other one's queue.
struct PhoneRemovalQueue {
    let directory: URL

    private func file(_ key: String) -> URL {
        let digest = SHA256.hash(data: Data(key.utf8)).map { String(format: "%02x", $0) }.joined()
        return directory.appendingPathComponent(digest).appendingPathExtension("json")
    }

    func enqueue(_ key: String) throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true,
                                                attributes: [.posixPermissions: 0o700])
        try JSONEncoder().encode(key).write(to: file(key), options: .atomic)
    }

    func contains(_ key: String) -> Bool {
        FileManager.default.fileExists(atPath: file(key).path)
    }

    func pending() -> [String] {
        let files = (try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)) ?? []
        return files.filter { $0.pathExtension == "json" }.compactMap { url in
            guard let data = try? Data(contentsOf: url),
                  let key = try? JSONDecoder().decode(String.self, from: data),
                  file(key).lastPathComponent == url.lastPathComponent else { return nil }
            return key
        }
    }

    func canSend(_ key: String, active: [String]) -> Bool {
        contains(key) && !active.contains(key)
    }

    func finish(_ key: String) { try? FileManager.default.removeItem(at: file(key)) }
}
