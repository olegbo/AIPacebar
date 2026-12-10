import Foundation
import Darwin

/// User choices shared by Mac builds. Sign-in data and security-scoped bookmarks are not stored here.
public struct SharedMacSettings: Codable, Equatable {
    public struct Schedule: Codable, Equatable {
        public let startMinute: Int
        public let endMinute: Int
        public let workdays: [Int]
        public let hasNoWorkingTime: Bool

        public init(_ schedule: WorkSchedule) {
            startMinute = schedule.startMinute
            endMinute = schedule.endMinute
            workdays = schedule.workdays.sorted()
            hasNoWorkingTime = schedule.hasNoWorkingTime
        }

        public var value: WorkSchedule {
            WorkSchedule(startMinute: startMinute, endMinute: endMinute, workdays: Set(workdays),
                         hasNoWorkingTime: hasNoWorkingTime)
        }
    }

    public var schedule: Schedule?
    public var providers: [String]?
    public var launchAtLogin: Bool?

    public init(schedule: WorkSchedule? = nil, layout: BarLayout? = nil, launchAtLogin: Bool? = nil) {
        self.schedule = schedule.map(Schedule.init)
        providers = layout?.providers.map(\.rawValue)
        self.launchAtLogin = launchAtLogin
    }

    public var layout: BarLayout? {
        providers.map { BarLayout(providers: Set($0.compactMap(ProviderID.init(rawValue:)))) }
    }

    /// First setup fills gaps only. Connecting a second build never overwrites shared choices.
    public mutating func fillMissing(from other: SharedMacSettings) {
        if schedule == nil { schedule = other.schedule }
        if providers == nil { providers = other.providers }
        if launchAtLogin == nil { launchAtLogin = other.launchAtLogin }
    }
}

public struct SharedMacSettingsFile {
    public static let filename = "settings.json"
    public static let applicationID = "dev.oleg.aipacebar"
    public static let oldPreviewID = "dev.oleg.aipacebar.cursorpreview"
    public static let groupID = "XCM3V46RCT.dev.oleg.aipacebar.settings"
    public let folder: URL

    public init(folder: URL) { self.folder = folder }

    public static func standaloneFolder(in home: URL) -> URL {
        home.appendingPathComponent("Library/Application Support/AIPacebar/Settings", isDirectory: true)
    }

    public func initialize(with legacy: SharedMacSettings) throws -> SharedMacSettings {
        try update { $0.fillMissing(from: legacy) }
    }

    public func read() throws -> SharedMacSettings {
        do {
            return try JSONDecoder().decode(SharedMacSettings.self, from: Data(contentsOf: folder.appendingPathComponent(Self.filename)))
        } catch let error as CocoaError where error.code == .fileReadNoSuchFile {
            return SharedMacSettings()
        }
    }

    /// Writes in different processes merge one setting at a time, even when both builds are open.
    @discardableResult
    public func update(_ edit: (inout SharedMacSettings) -> Void) throws -> SharedMacSettings {
        let descriptor = open(folder.appendingPathComponent(".settings.lock").path, O_RDWR | O_CREAT | O_NOFOLLOW, 0o600)
        guard descriptor >= 0 else { throw Self.posixError() }
        defer { close(descriptor) }
        while flock(descriptor, LOCK_EX) != 0 {
            guard errno == EINTR else { throw Self.posixError() }
        }
        defer { flock(descriptor, LOCK_UN) }
        let current = try read()
        var edited = current
        edit(&edited)
        let url = folder.appendingPathComponent(Self.filename)
        if current != edited || !FileManager.default.fileExists(atPath: url.path) {
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
            try encoder.encode(edited).write(to: url, options: .atomic)
        }
        return edited
    }

    /// The separate preview used its own domain. When both legacy files exist, use the newer
    /// saved choice for each field and leave the original files untouched.
    public static func legacyPreferences(in files: [URL]) -> SharedMacSettings {
        let entries = files.compactMap { url -> (Date, [String: Any])? in
            guard let data = try? Data(contentsOf: url),
                  let values = (try? PropertyListSerialization.propertyList(from: data, options: [], format: nil)) as? [String: Any]
            else { return nil }
            let date = (try? url.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
            return (date, values)
        }.sorted { $0.0 > $1.0 }
        return SharedMacSettings(schedule: entries.lazy.compactMap { SettingsStore.legacySchedule(in: $0.1) }.first,
                                 layout: entries.lazy.compactMap { SettingsStore.legacyLayout(in: $0.1) }.first)
    }

    private static func posixError() -> POSIXError {
        POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
    }
}
