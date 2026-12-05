import Foundation

/// Two positions on the same seven-unit scale: the weekly quota and calendar time.
public struct PacePill: Equatable, Sendable {
    public static let days = 7
    public static let duration = TimeInterval(days * 86_400)

    public let used: Double
    public let elapsed: Double

    public init?(usedPercent: Double, resetsAt: Date, now: Date) {
        guard usedPercent.isFinite, now < resetsAt else { return nil }
        used = min(max(usedPercent / 100, 0), 1)
        elapsed = min(max(1 - resetsAt.timeIntervalSince(now) / Self.duration, 0), 1)
    }

    public var usedUnits: String { Self.units(used) }
    public var elapsedUnits: String { Self.units(elapsed) }
    public var label: String { "\(usedUnits) vs \(elapsedUnits)/\(Self.days)" }

    private static func units(_ fraction: Double) -> String {
        let tenths = Int((fraction * Double(days * 10)).rounded())
        return tenths % 10 == 0 ? "\(tenths / 10)" : "\(tenths / 10).\(tenths % 10)"
    }
}
