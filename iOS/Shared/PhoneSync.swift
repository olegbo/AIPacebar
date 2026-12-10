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
        let now = Date()
        return display?.settings.schedule != old.display?.settings.schedule
            || display?.settings.timeZone != old.display?.settings.timeZone
            || UsageSource.allCases.contains { source in
                let before = old[source]
                let after = self[source]
                return before?.usedPercent != after?.usedPercent || before?.resetAt != after?.resetAt
                    || before.map { $0.staleAt <= now } != after.map { $0.staleAt <= now }
            }
    }
}

struct WidgetSourceSnapshot: Identifiable {
    let id: UUID?
    let name: String
    let number: Int
    let readings: Readings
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

@MainActor
enum PhoneSync {
    struct Connection: Codable, Equatable, Identifiable, Sendable {
        let id: UUID
        var source: UUID?
        var name: String
        var readerKey: String
        var installation: UUID
    }

    private struct Legacy: Codable {
        let url: URL
        let readerKey: String
        let installation: UUID
    }
    private struct SecureState: Codable {
        let device: UUID
        var connections: [Connection]
    }

    private struct Identity: Codable {
        let source: UUID
        let installation: UUID
    }

    private struct BindingRequest: Encodable { let device: UUID }
    private struct Redeem: Encodable {
        let code: String
        let device: UUID
        let expected_source: UUID?
        let reconnect: Bool
    }
    private struct Issued: Decodable {
        let reader_key: String
        let source: UUID
        let installation: UUID
        let reused_reader: Bool?
    }
    struct Registration: Codable, Equatable {
        let token: String?
        enum CodingKeys: String, CodingKey { case token }
        func encode(to encoder: Encoder) throws {
            var container = encoder.container(keyedBy: CodingKeys.self)
            try container.encode(token, forKey: .token)
        }
    }
    private struct PushRequest: Encodable {
        let token: String?
        let sequence: Int64
        enum CodingKeys: String, CodingKey { case token, sequence }
        func encode(to encoder: Encoder) throws {
            var container = encoder.container(keyedBy: CodingKeys.self)
            try container.encode(token, forKey: .token)
            try container.encode(sequence, forKey: .sequence)
        }
    }
    private struct PushReceipt: Codable {
        let registration: Registration
        let sequence: Int64
    }

    enum Failure: Error {
        case settings, server, unauthorized, conflict
        case widgetSequence(Int64)
    }

    private final class NoRedirect: NSObject, URLSessionTaskDelegate {
        func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                        newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) {
            completionHandler(nil)
        }
    }

    private static let group = "group.dev.oleg.aipacebar.phone"
    private static var shared: UserDefaults? { UserDefaults(suiteName: group) }
    private static let keychain = PhoneKeychain(group: group, service: "dev.oleg.aipacebar.phone.sync")
    private static let removalQueue = KeychainRemovalQueue(
        keychain: PhoneKeychain(group: group, service: "dev.oleg.aipacebar.phone.revocations"))
    private static var legacyRemovalQueue: PhoneRemovalQueue? {
        FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: group)
            .map { PhoneRemovalQueue(directory: $0.appendingPathComponent("PendingPhoneRemovals", isDirectory: true)) }
    }
    private static let session = URLSession(configuration: .ephemeral, delegate: NoRedirect(), delegateQueue: nil)
    private static let cloud = URL(string: "https://aipacebar.olegb.dev")!
    private static let connectionsKey = "phone.connections.v1"
    private static let secureMarker = "phone.secureStorageInitialized"
    private static let removalsKey = "phone.pendingRemovals"
    private static let selectedKey = "phone.widgetSource"
    private static let selectedSourcesKey = "phone.widgetSources"
    static let widgetSourceLimit = 2
    private static var reconciling = false
    private static var needsReconcile = false

    static var connections: [Connection] {
        (try? secureState().connections) ?? []
    }

    private static func legacyConnections() -> [Connection] {
        if let saved = load([Connection].self, connectionsKey) { return saved }
        guard let old = load(Legacy.self, "config"),
              old.url == cloud || old.url.absoluteString == cloud.absoluteString + "/" else { return [] }
        return [.init(id: old.installation, source: nil, name: "", readerKey: old.readerKey,
                      installation: old.installation)]
    }

    private static func secureState() throws -> SecureState {
        guard let shared else { throw Failure.settings }
        if let existing = try keychain.read(SecureState.self, "state") {
            if !shared.bool(forKey: secureMarker) {
                try migrateRevocations()
                finishMigration(existing.connections)
            } else if legacyStorageKeys(existing.connections).contains(where: { shared.object(forKey: $0) != nil }) {
                finishMigration(existing.connections)
            }
            return existing
        }
        let migrate = !shared.bool(forKey: secureMarker)
        let previous = migrate ? legacyConnections() : []
        if migrate {
            if let old = previous.first, load(Readings.self, cacheKey(old)) == nil,
               let readings = load(Readings.self, "readings")
                    ?? load(Reading.self, "lastReading").map({ Readings(items: [$0]) }) {
                save(readings, cacheKey(old))
            }
            if let old = load(Registration.self, "registration") {
                _ = try keychain.insertIfMissing(old, "registration")
            }
            try migrateRevocations()
        }
        // A restored preferences database has the marker but no device-only keys.
        let initial = SecureState(device: (migrate ? load(UUID.self, "phone.device") : nil) ?? UUID(),
                                  connections: previous)
        let saved = try keychain.insertIfMissing(initial, "state")
        if !migrate { discardLegacyRevocations() }
        finishMigration(previous)
        return saved
    }

    static var widgetConnections: [Connection] {
        let all = connections
        if let ids = load([UUID].self, selectedSourcesKey) {
            return Array(all.filter { ids.contains($0.id) }.prefix(widgetSourceLimit))
        }
        let legacy = load(UUID.self, selectedKey)
        return (all.first { $0.id == legacy } ?? all.first).map { [$0] } ?? []
    }

    static var isDemo: Bool { shared?.bool(forKey: "demoMode") == true }
    static var visibleProviders: [UsageSource] {
        shared.map(PhoneProviders.load(from:)) ?? UsageSource.allCases
    }

    static func saveVisibleProviders(_ providers: Set<UsageSource>) {
        if let shared { PhoneProviders.save(providers, to: shared) }
    }

    static func selectWidgetSources(_ ids: Set<UUID>) {
        let ordered = connections.map(\.id).filter { ids.contains($0) }
        save(Array(ordered.prefix(widgetSourceLimit)), selectedSourcesKey)
    }

    static func rename(_ id: UUID, _ name: String) throws {
        var all = try secureState().connections
        guard let index = all.firstIndex(where: { $0.id == id }) else { return }
        all[index].name = cleanName(name)
        try persist(all)
    }

    private static func cleanName(_ name: String) -> String {
        String(name.trimmingCharacters(in: .whitespacesAndNewlines).prefix(60))
    }

    private static func persist(_ all: [Connection]) throws {
        var state = try secureState()
        state.connections = all
        try keychain.write(state, "state")
    }

    private static func finishMigration(_ previous: [Connection]) {
        for key in legacyStorageKeys(previous) {
            shared?.removeObject(forKey: key)
        }
        shared?.set(true, forKey: secureMarker)
    }

    private static func legacyStorageKeys(_ previous: [Connection]) -> [String] {
        [connectionsKey, "phone.device", "config", "readings", "lastReading", "registration", "registered"]
            + previous.map(pushKey)
    }

    private static func migrateRevocations() throws {
        for key in load([String].self, removalsKey) ?? [] { try removalQueue.enqueue(key) }
        if let files = legacyRemovalQueue {
            for key in files.pending() { try removalQueue.enqueue(key) }
        }
        discardLegacyRevocations()
    }

    private static func discardLegacyRevocations() {
        shared?.removeObject(forKey: removalsKey)
        if let files = legacyRemovalQueue {
            for key in files.pending() { files.finish(key) }
        }
    }

    private static func cacheKey(_ item: Connection) -> String { "phone.readings.\(item.id)" }
    private static func pushKey(_ item: Connection) -> String { "phone.push.\(item.id)" }

    static var cached: Readings {
        if isDemo { return demoReadings() }
        return widgetConnections.first.map(cached(_:)) ?? .init()
    }

    static var widgetSnapshots: [WidgetSourceSnapshot] {
        if isDemo { return [.init(id: nil, name: "", number: 1, readings: demoReadings())] }
        let all = connections
        return widgetConnections.map { item in
            .init(id: item.id, name: item.name,
                  number: (all.firstIndex { $0.id == item.id } ?? 0) + 1, readings: cached(item))
        }
    }
    static func cached(_ item: Connection) -> Readings {
        load(Readings.self, cacheKey(item)) ?? .init()
    }

    private static func load<T: Decodable>(_ type: T.Type, _ key: String) -> T? {
        guard let data = shared?.data(forKey: key) else { return nil }
        return try? JSONDecoder().decode(type, from: data)
    }

    private static func save<T: Encodable>(_ value: T, _ key: String) {
        if let data = try? JSONEncoder().encode(value) { shared?.set(data, forKey: key) }
    }

    private static func bind(_ reader: String, device: UUID) async throws -> Identity {
        let data = try await send("PUT", "v1/phone", reader: reader, body: BindingRequest(device: device))
        return try JSONDecoder().decode(Identity.self, from: data)
    }

    // The cloud knows the real installation ID even for an imported reader key.
    static func migrateIfNeeded() async {
        guard let device = try? secureState().device else { return }
        for entry in connections where entry.source == nil {
            guard let identity = try? await bind(entry.readerKey, device: device) else { continue }
            var all = connections
            guard let index = all.firstIndex(where: { $0.id == entry.id && $0.readerKey == entry.readerKey })
            else { continue }
            all[index].source = identity.source
            all[index].installation = identity.installation
            try? persist(all)
        }
    }

    static func connect(_ input: String, name: String, replacing id: UUID? = nil) async throws {
        guard shared != nil else { throw Failure.settings }
        let key = input.trimmingCharacters(in: .whitespacesAndNewlines)
        let code = key.range(of: "^p_[A-Za-z0-9_-]{43}$", options: .regularExpression) != nil
        guard code || key.range(of: "^(?:r_)?[A-Za-z0-9_-]{43}$", options: .regularExpression) != nil
        else { throw Failure.settings }
        if id != nil && !code { throw Failure.settings }
        await migrateIfNeeded()
        await retryRemovals()
        let device = try secureState().device
        let proposed: Identity
        let reader: String
        var reusedID: UUID?
        if code {
            let existing = connections.first { $0.id == id }
            if id != nil && existing == nil { throw Failure.settings }
            let legacy = connections.first { $0.source == nil }
            let hint = existing ?? legacy
            let data = try await send("POST", "v1/pairing/redeem", reader: hint?.readerKey,
                                      body: Redeem(code: key, device: device, expected_source: existing?.source,
                                                   reconnect: existing != nil))
            let issued = try JSONDecoder().decode(Issued.self, from: data)
            guard issued.reader_key.range(of: "^r_[A-Za-z0-9_-]{43}$", options: .regularExpression) != nil
            else { throw Failure.server }
            proposed = .init(source: issued.source, installation: issued.installation)
            reader = issued.reader_key
            if issued.reused_reader == true { reusedID = hint?.id }
        } else {
            if try removalQueue.contains(key) || (load([String].self, removalsKey) ?? []).contains(key)
                || legacyRemovalQueue?.contains(key) == true {
                throw Failure.conflict
            }
            proposed = try await bind(key, device: device)
            reader = key
        }
        var all = connections
        var retiredReaders: [String] = []
        var widgetReplacement: Set<UUID>?
        let title = cleanName(name)
        let match = all.firstIndex { $0.source == proposed.source || $0.installation == proposed.installation }
        let selected = (id ?? reusedID).flatMap { id in all.firstIndex { $0.id == id } }
        if let index = selected ?? match {
            let previous = all[index]
            all[index].source = proposed.source
            all[index].readerKey = reader
            all[index].installation = proposed.installation
            if !title.isEmpty { all[index].name = title }
            if previous.installation != proposed.installation && previous.id != reusedID {
                shared?.removeObject(forKey: cacheKey(previous))
                retiredReaders.append(previous.readerKey)
            }
            try? keychain.remove(pushKey(all[index]))
            if let match, match != index {
                let duplicate = all.remove(at: match)
                var selectedIDs = Set(widgetConnections.map(\.id))
                if selectedIDs.remove(duplicate.id) != nil {
                    selectedIDs.insert(previous.id)
                    widgetReplacement = selectedIDs
                }
                if duplicate.installation != proposed.installation { retiredReaders.append(duplicate.readerKey) }
                shared?.removeObject(forKey: cacheKey(duplicate))
                try? keychain.remove(pushKey(duplicate))
            }
        } else {
            all.append(.init(id: UUID(), source: proposed.source, name: title, readerKey: reader,
                             installation: proposed.installation))
        }
        for key in retiredReaders { try removalQueue.enqueue(key) }
        try persist(all)
        if let widgetReplacement { selectWidgetSources(widgetReplacement) }
        setDemo(false)
    }

    static func remove(_ item: Connection) throws {
        // Save access for an eventual scoped revoke, even when removal is done offline.
        let all = try secureState().connections
        try removalQueue.enqueue(item.readerKey)
        try persist(all.filter { $0.id != item.id })
        shared?.removeObject(forKey: cacheKey(item))
        try? keychain.remove(pushKey(item))
    }

    private static func retryRemovals() async {
        guard (try? secureState()) != nil else { return }
        for key in (try? removalQueue.pending()) ?? [] {
            guard let state = try? secureState(), !state.connections.contains(where: { $0.readerKey == key })
            else { continue }
            do {
                _ = try await send("DELETE", "v1/phone", reader: key, body: Optional<Int>.none)
                try removalQueue.finish(key)
            } catch Failure.unauthorized {
                try? removalQueue.finish(key)
            } catch {
                continue
            }
        }
    }

    static func setDemo(_ enabled: Bool) { shared?.set(enabled, forKey: "demoMode") }

    private static func demoReadings() -> Readings {
        let now = Date()
        let reset = now.addingTimeInterval(86_400)
        return .init(items: [
            .init(provider: .claude, usedPercent: 78.57, resetAt: reset, observedAt: now),
            .init(provider: .codex, usedPercent: 48.57, resetAt: reset, observedAt: now),
        ])
    }

    private static func send<T: Encodable>(_ method: String, _ path: String, reader: String? = nil,
                                           body: T?) async throws -> Data {
        var request = URLRequest(url: cloud.appendingPathComponent(path),
                                 cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 8)
        request.httpMethod = method
        if let reader { request.setValue("Bearer \(reader)", forHTTPHeaderField: "Authorization") }
        if let body {
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.httpBody = try JSONEncoder().encode(body)
        }
        let (data, response) = try await session.data(for: request)
        guard let code = (response as? HTTPURLResponse)?.statusCode else { throw Failure.server }
        if code == 401 { throw Failure.unauthorized }
        if code == 409 {
            if path.hasPrefix("v1/widgets/"),
               let revision = try? JSONDecoder().decode([String: Int64].self, from: data),
               let sequence = revision["sequence"], sequence >= 0, sequence < Int64.max {
                throw Failure.widgetSequence(sequence)
            }
            throw Failure.conflict
        }
        guard (200..<300).contains(code) else { throw Failure.server }
        return data
    }

    static func recordPushToken(_ token: Data?) {
        try? keychain.write(Registration(token: token?.map { String(format: "%02x", $0) }.joined()), "registration")
    }

    static func registerIfNeeded() async {
        needsReconcile = true
        guard !reconciling else { return }
        reconciling = true
        defer { reconciling = false }
        while needsReconcile {
            needsReconcile = false
            await reconcile()
        }
    }

    private static func reconcile() async {
        await retryRemovals()
        for item in connections {
            await reconcile(item)
        }
    }

    private static func reconcile(_ entry: Connection) async {
        let key = pushKey(entry)
        let previous = try? keychain.read(PushReceipt.self, key)
        var sequence = previous?.sequence ?? 0
        for attempt in 0..<3 {
            guard connections.contains(where: { $0.id == entry.id && $0.readerKey == entry.readerKey })
            else { return }
            let registration = desiredRegistration(for: entry)
            if attempt == 0, previous?.registration == registration { return }
            do {
                let payload = PushRequest(token: registration.token, sequence: sequence + 1)
                _ = try await send("PUT", "v1/widgets/\(entry.installation.uuidString)",
                                   reader: entry.readerKey, body: payload)
                if connections.contains(where: { $0.id == entry.id && $0.readerKey == entry.readerKey }) {
                    if ((try? keychain.read(PushReceipt.self, key))?.sequence ?? 0) <= payload.sequence {
                        try keychain.write(PushReceipt(registration: registration, sequence: payload.sequence), key)
                    }
                    if desiredRegistration(for: entry) != registration { needsReconcile = true }
                }
                return
            } catch Failure.widgetSequence(let current) {
                sequence = current
            } catch { return } // Reconcile again on the next app refresh or widget timeline.
        }
    }

    private static func desiredRegistration(for item: Connection) -> Registration {
        let token = (try? keychain.read(Registration.self, "registration"))?.token
        return Registration(token: !isDemo && widgetConnections.contains { $0.id == item.id } ? token : nil)
    }

    static func refreshWidgetSources() async {
        guard !isDemo else { return }
        await withTaskGroup(of: Void.self) { group in
            for entry in widgetConnections {
                group.addTask { _ = try? await latest(entry) }
            }
        }
    }

    static func latest(_ entry: Connection) async throws -> Readings {
        let data: Data
        do {
            data = try await send("GET", "v1/view", reader: entry.readerKey, body: Optional<Int>.none)
        } catch Failure.unauthorized {
            if connections.contains(where: { $0.id == entry.id && $0.readerKey == entry.readerKey }) {
                save(Readings(), cacheKey(entry))
            }
            throw Failure.unauthorized
        }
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
        let view = try decoder.decode(PhoneViewResponse.self, from: data)
        guard !isDemo, connections.contains(where: { $0.id == entry.id && $0.readerKey == entry.readerKey })
        else { return .init() }
        let previous = cached(entry)
        let display = if let old = previous.display, old.updatedAt > (view.display?.updatedAt ?? .distantPast) {
            old
        } else {
            view.display
        }
        let result = Readings(items: UsageSource.allCases.compactMap { source in
            guard let new = view.readings.first(where: { $0.source == source }) else { return nil }
            if let old = previous[source], old.observedAt > new.observedAt { return old }
            return new
        }, display: display)
        save(result, cacheKey(entry))
        return result
    }
}
