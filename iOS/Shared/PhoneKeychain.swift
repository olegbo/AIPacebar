import CryptoKit
import Foundation
import Security

struct PhoneKeychain {
    let group: String
    let service: String

    private func query(_ account: String? = nil) -> [String: Any] {
        var query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrAccessGroup as String: group,
            kSecAttrService as String: service,
            kSecAttrSynchronizable as String: false,
        ]
        if let account { query[kSecAttrAccount as String] = account }
        return query
    }

    struct Failure: Error { let status: OSStatus }

    func read<T: Decodable>(_ type: T.Type, _ account: String) throws -> T? {
        var request = query(account)
        request[kSecReturnData as String] = true
        var value: CFTypeRef?
        let status = SecItemCopyMatching(request as CFDictionary, &value)
        if status == errSecItemNotFound { return nil }
        guard status == errSecSuccess, let data = value as? Data else { throw Failure(status: status) }
        return try JSONDecoder().decode(type, from: data)
    }

    // The app and widget may both be the first process to launch after an upgrade.
    func insertIfMissing<T: Codable>(_ value: T, _ account: String) throws -> T {
        var request = query(account)
        request[kSecValueData as String] = try JSONEncoder().encode(value)
        request[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        let status = SecItemAdd(request as CFDictionary, nil)
        if status == errSecSuccess { return value }
        if status == errSecDuplicateItem, let existing = try read(T.self, account) { return existing }
        throw Failure(status: status)
    }

    func write<T: Codable>(_ value: T, _ account: String) throws {
        let attributes = [kSecValueData as String: try JSONEncoder().encode(value)]
        let status = SecItemUpdate(query(account) as CFDictionary, attributes as CFDictionary)
        if status == errSecItemNotFound {
            // If another process inserted first, finish this update without changing protection.
            _ = try insertIfMissing(value, account)
            let updated = SecItemUpdate(query(account) as CFDictionary, attributes as CFDictionary)
            guard updated == errSecSuccess else { throw Failure(status: updated) }
        } else if status != errSecSuccess {
            throw Failure(status: status)
        }
    }

    func remove(_ account: String) throws {
        let status = SecItemDelete(query(account) as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else { throw Failure(status: status) }
    }

    func values<T: Decodable>(_ type: T.Type) throws -> [T] {
        var request = query()
        request[kSecMatchLimit as String] = kSecMatchLimitAll
        request[kSecReturnData as String] = true
        var value: CFTypeRef?
        let status = SecItemCopyMatching(request as CFDictionary, &value)
        if status == errSecItemNotFound { return [] }
        guard status == errSecSuccess, let entries = value as? [Data] else { throw Failure(status: status) }
        return try entries.map { try JSONDecoder().decode(type, from: $0) }
    }
}

struct KeychainRemovalQueue {
    let keychain: PhoneKeychain

    private func item(_ key: String) -> String {
        SHA256.hash(data: Data(key.utf8)).map { String(format: "%02x", $0) }.joined()
    }

    func enqueue(_ key: String) throws { _ = try keychain.insertIfMissing(key, item(key)) }
    func contains(_ key: String) throws -> Bool { try keychain.read(String.self, item(key)) != nil }
    func pending() throws -> [String] { try keychain.values(String.self) }
    func finish(_ key: String) throws { try keychain.remove(item(key)) }
}
