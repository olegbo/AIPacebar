import Foundation

/// Quota used and time elapsed, compared as fractions of the same window.
public struct PacePill: Equatable, Sendable {
    public static let days = 7
    public static let duration = TimeInterval(days * 86_400)

    public enum Status: Equatable, Sendable {
        case underPace, onPace, overPace
    }

    /// An inclusive band of five percentage points on either side of the expected pace.
    private static let paceTolerance = 0.05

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
    public var percentLabel: String { "\(Self.percent(used))% vs \(Self.percent(elapsed))%" }
    public var status: Status { Self.status(used: used, elapsed: elapsed) }

    static func displayedFraction(_ fraction: Double, asPercent: Bool) -> Double {
        let full = asPercent ? percent(fraction) == 100 : unitTenths(fraction) == days * 10
        return full ? 1 : fraction
    }

    static func status(used: Double, elapsed: Double) -> Status {
        let difference = used - elapsed
        if abs(difference) <= paceTolerance + Double.ulpOfOne { return .onPace }
        return difference < 0 ? .underPace : .overPace
    }

    private static func units(_ fraction: Double) -> String {
        let tenths = unitTenths(fraction)
        return tenths % 10 == 0 ? "\(tenths / 10)" : "\(tenths / 10).\(tenths % 10)"
    }

    private static func unitTenths(_ fraction: Double) -> Int {
        Int((fraction * Double(days * 10)).rounded())
    }

    private static func percent(_ fraction: Double) -> Int {
        Int((fraction * 100).rounded())
    }
}
