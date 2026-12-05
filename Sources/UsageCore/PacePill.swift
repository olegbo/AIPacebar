import Foundation

/// Two positions on the same seven-unit scale: weekly quota and elapsed time.
public struct PacePill: Equatable, Sendable {
    public static let days = 7
    public static let duration = TimeInterval(days * 86_400)

    public let used: Double
    public let elapsed: Double

    public init?(usedPercent: Double, resetsAt: Date, now: Date) {
        guard now < resetsAt else { return nil }
        self.init(used: usedPercent / 100, elapsed: 1 - resetsAt.timeIntervalSince(now) / Self.duration)
    }

    init?(used: Double, elapsed: Double) {
        guard used.isFinite, elapsed.isFinite else { return nil }
        self.used = min(max(used, 0), 1)
        self.elapsed = min(max(elapsed, 0), 1)
    }

    public var usedUnits: String { Self.units(used) }
    public var elapsedUnits: String { Self.units(elapsed) }
    public var label: String { "\(usedUnits) vs \(elapsedUnits)/\(Self.days)" }

    private static func units(_ fraction: Double) -> String {
        let tenths = Int((fraction * Double(days * 10)).rounded())
        return tenths % 10 == 0 ? "\(tenths / 10)" : "\(tenths / 10).\(tenths % 10)"
    }
}
