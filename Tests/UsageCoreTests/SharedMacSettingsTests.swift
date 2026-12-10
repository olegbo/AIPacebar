import Foundation
import Testing
@testable import UsageCore

@Suite struct SharedMacSettingsTests {
    @Test func buildsShareScheduleLayoutAndLoginChoiceWithoutOverwritingEachOther() throws {
        try withFolder { folder in
            let firstBuild = SharedMacSettingsFile(folder: folder)
            let secondBuild = SharedMacSettingsFile(folder: folder)
            let chosen = WorkSchedule(startMinute: 420, endMinute: 1320, workdays: Set(1...7))
            let initial = try firstBuild.initialize(with: .init(schedule: chosen, launchAtLogin: true))
            #expect(initial.schedule?.value == chosen)
            let emptyLayout = BarLayout(providers: [])
            _ = try secondBuild.initialize(with: .init(schedule: .standard, layout: emptyLayout, launchAtLogin: false))
            let shared = try firstBuild.read()
            #expect(shared.schedule?.value == chosen)
            #expect(shared.layout == emptyLayout)
            #expect(shared.launchAtLogin == true)
            let later = try secondBuild.update { $0.launchAtLogin = false }
            #expect(later.launchAtLogin == false)
            #expect(try firstBuild.read() == later)
            #expect(later.schedule?.value == chosen)
        }
    }

    @Test func migrationTakesTheNewestSavedScheduleAndPreservesAnExplicitEmptyLayout() throws {
        try withFolder { folder in
            let old = folder.appendingPathComponent("main.plist")
            let preview = folder.appendingPathComponent("preview.plist")
            func write(_ url: URL, _ values: [String: Any], _ timestamp: TimeInterval) throws {
                try PropertyListSerialization.data(fromPropertyList: values, format: .binary, options: 0).write(to: url)
                try FileManager.default.setAttributes([.modificationDate: Date(timeIntervalSince1970: timestamp)],
                                                      ofItemAtPath: url.path)
            }
            try write(old, ["work.startMinute": 600, "work.endMinute": 1320,
                            "providers.enabled": [], "secret": "not a preference"], 100)
            try write(preview, ["work.startMinute": 420, "work.endMinute": 1140,
                                "work.days": [1, 2, 3, 4, 5, 6, 7]], 200)
            let imported = SharedMacSettingsFile.legacyPreferences(in: [old, preview])
            #expect(imported.schedule?.value == WorkSchedule(startMinute: 420, endMinute: 1140, workdays: Set(1...7)))
            #expect(imported.layout == BarLayout(providers: []))
            let file = SharedMacSettingsFile(folder: folder)
            _ = try file.initialize(with: imported)
            let written = try String(contentsOf: folder.appendingPathComponent(SharedMacSettingsFile.filename), encoding: .utf8)
            #expect(!written.contains("secret"))
        }
    }

    @Test func anUnreadableFileIsNotReplacedWithDefaultSettings() throws {
        try withFolder { folder in
            let url = folder.appendingPathComponent(SharedMacSettingsFile.filename)
            let original = Data("bad json".utf8)
            try original.write(to: url)
            let file = SharedMacSettingsFile(folder: folder)
            #expect(throws: DecodingError.self) { try file.initialize(with: .init(schedule: .standard)) }
            #expect(try Data(contentsOf: url) == original)
        }
    }

    private func withFolder(_ use: (URL) throws -> Void) throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        try use(folder)
    }
}
