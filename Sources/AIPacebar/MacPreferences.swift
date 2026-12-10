import Foundation
import Security
import UsageCore

/// Keeps the last good preferences when the shared container is temporarily inaccessible.
@MainActor
final class MacPreferences {
    private static let legacyLoginKey = "settings.launchAtLogin"
    private let defaults: UserDefaults
    private let legacy: SettingsStore
    private(set) var settings = SharedMacSettings()

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        legacy = SettingsStore(defaults: defaults)
    }

    private lazy var hasGroupEntitlement: Bool = {
        guard let task = SecTaskCreateFromSelf(nil),
              let groups = SecTaskCopyValueForEntitlement(task, "com.apple.security.application-groups" as CFString, nil) as? [String]
        else { return false }
        return groups.contains(SharedMacSettingsFile.groupID)
    }()

    private var standaloneFolder: URL {
        SharedMacSettingsFile.standaloneFolder(in: FileManager.default.homeDirectoryForCurrentUser)
    }

    func prepare(nativeLoginEnabled: Bool) throws {
        var migration = SharedMacSettings(schedule: legacy.loadSavedSchedule(), layout: legacy.loadLayout(),
                                          launchAtLogin: defaults.object(forKey: Self.legacyLoginKey) as? Bool ?? nativeLoginEnabled)
        #if !AIPACEBAR_APP_STORE
        let preferences = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Preferences")
        let domains = [SharedMacSettingsFile.applicationID, SharedMacSettingsFile.oldPreviewID]
        var recent = SharedMacSettingsFile.legacyPreferences(in: domains.map {
            preferences.appendingPathComponent($0 + ".plist")
        })
        recent.fillMissing(from: migration)
        // The previous standalone build may already have migrated the user's real choices.
        if let previous = try? SharedMacSettingsFile(folder: standaloneFolder).read() {
            migration = previous
            migration.fillMissing(from: recent)
        } else {
            migration = recent
        }
        #endif
        if settings == SharedMacSettings() { settings = migration }
        settings = try withFile { try $0.initialize(with: migration) }
    }

    func refresh() throws {
        settings = try withFile { try $0.read() }
    }

    func loadLayout() -> BarLayout? { settings.layout }
    func loadSchedule() -> WorkSchedule { settings.schedule?.value ?? .standard }

    func saveSchedule(_ schedule: WorkSchedule) throws {
        try update { $0.schedule = .init(schedule) }
    }

    func saveLayout(_ layout: BarLayout) throws {
        try update { $0.providers = layout.providers.map(\.rawValue) }
    }

    func saveLaunchAtLogin(_ enabled: Bool) throws {
        try update { $0.launchAtLogin = enabled }
    }

    private func update(_ edit: (inout SharedMacSettings) -> Void) throws {
        settings = try withFile { try $0.update(edit) }
    }

    private func withFile<T>(_ use: (SharedMacSettingsFile) throws -> T) throws -> T {
        let folder: URL
        if hasGroupEntitlement {
            guard let group = FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: SharedMacSettingsFile.groupID)
            else { throw CocoaError(.fileReadNoPermission) }
            folder = group.appendingPathComponent("Settings", isDirectory: true)
        } else {
            #if AIPACEBAR_APP_STORE
            // A Store build must never open a second, private settings file.
            throw CocoaError(.fileReadNoPermission)
            #else
            // Ad-hoc builds cannot obtain the team entitlement, so don't access its container at all.
            folder = standaloneFolder
            #endif
        }
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true,
                                                attributes: [.posixPermissions: 0o700])
        return try use(SharedMacSettingsFile(folder: folder))
    }
}
