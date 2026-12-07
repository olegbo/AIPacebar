import SwiftUI

/// Shared glass-inspired face for the mobile app, WidgetKit and macOS status images.
public struct PacePillView: View {
    public enum Brand: Sendable {
        case claude, codex, cursorModels, cursorOtherModels

        var label: String {
            switch self {
            case .claude: return "CL"
            case .codex: return "CX"
            case .cursorModels: return "CM"
            case .cursorOtherModels: return "CO"
            }
        }

        fileprivate var colors: [Color] {
            switch self {
            case .claude: return [Color(red: 0.93, green: 0.67, blue: 0.57),
                                  Color(red: 217/255, green: 119/255, blue: 87/255),
                                  Color(red: 0.67, green: 0.33, blue: 0.24)]
            case .codex: return [Color(red: 0.62, green: 0.51, blue: 1),
                                 Color(red: 0.40, green: 0.37, blue: 0.89),
                                 Color(red: 0.24, green: 0.50, blue: 0.95)]
            case .cursorModels: return [.mint, .teal, .teal.opacity(0.7)]
            case .cursorOtherModels: return [.pink, .purple, .purple.opacity(0.7)]
            }
        }
    }

    private let brand: Brand
    private let pace: PacePill?
    private let height: CGFloat
    private let monochrome: Bool
    private let stale: Bool
    private let badge: Text?
    private let highContrastBands: Bool
    private let usesPercentages: Bool
    private let colorByPace: Bool

    public init(brand: Brand, pace: PacePill?, height: CGFloat = 30, monochrome: Bool = false,
                stale: Bool = false, badge: Text? = nil, highContrastBands: Bool = false,
                usesPercentages: Bool = false, colorByPace: Bool = false) {
        self.brand = brand
        self.pace = pace
        self.height = height
        self.monochrome = monochrome
        self.stale = stale
        self.badge = badge
        self.highContrastBands = highContrastBands
        self.usesPercentages = usesPercentages
        self.colorByPace = colorByPace
    }

    public var body: some View {
        HStack(spacing: height * 0.14) {
            Text(verbatim: brand.label)
                .font(.system(size: min(16, max(7, height * 0.44)), weight: .bold, design: .monospaced))
                .fixedSize()
                .accessibilityHidden(true)
            if let badge {
                badge.font(.system(size: max(8, height * 0.31), weight: .semibold))
                    .lineLimit(1)
                    .fixedSize()
            }
            Spacer(minLength: 0)
            if stale {
                Image(systemName: "clock.badge.exclamationmark")
                    .font(.system(size: height * 0.34, weight: .semibold))
            }
            Text(pace.map { usesPercentages ? $0.percentLabel : $0.label } ?? "—")
                .font(.system(size: min(16, max(7, height * 0.44)), weight: .semibold, design: .rounded).monospacedDigit())
                .lineLimit(1)
                .minimumScaleFactor(0.7)
        }
        .foregroundStyle(.white)
        .shadow(color: monochrome ? .clear : .black.opacity(0.8), radius: 1.5, y: 1)
        .padding(.leading, height * 0.15)
        .padding(.trailing, height * 0.32)
        .frame(height: height)
        .background { bands }
        .clipShape(Capsule())
        .overlay {
            Capsule().strokeBorder(
                LinearGradient(colors: outlineColors,
                               startPoint: .top, endPoint: .bottom),
                lineWidth: 1
            )
        }
    }

    private var paceAccent: Color? {
        guard colorByPace, !monochrome, let pace else { return nil }
        let rgb = Self.paceTint(for: pace.used - pace.elapsed)
        return Color(.sRGB, red: rgb.x, green: rgb.y, blue: rgb.z)
    }

    /// Equal usage and work time are yellow. Saturation reaches either end at 20 percentage points.
    static func paceTint(for difference: Double) -> SIMD3<Double> {
        let yellow = SIMD3(0.98, 0.80, 0.27)
        let green = SIMD3(0.29, 0.75, 0.46)
        let red = SIMD3(0.97, 0.33, 0.39)
        let endpoint = difference < 0 ? green : red
        let distance = min(abs(difference) / 0.20, 1)
        return yellow + (endpoint - yellow) * distance
    }

    private var outlineColors: [Color] {
        guard let accent = paceAccent else { return [.white.opacity(0.72), .white.opacity(0.22), .white.opacity(0.42)] }
        return [accent.opacity(stale ? 0.50 : 0.96), accent.opacity(stale ? 0.35 : 0.76)]
    }

    private var usedColors: [Color] {
        if monochrome { return [.white.opacity(0.65), .white.opacity(0.50)] }
        if let accent = paceAccent { return [accent.opacity(0.78), accent.opacity(0.56)] }
        return Array(brand.colors.prefix(2))
    }

    private var baseColors: [Color] {
        if monochrome { return [.white.opacity(0.12), .white.opacity(0.03)] }
        if colorByPace, pace == nil {
            return [Color(white: 0.30), Color(white: 0.19)]
        }
        return [Color(red: 0.25, green: 0.28, blue: 0.36).opacity(0.8),
                Color(red: 0.12, green: 0.14, blue: 0.22).opacity(0.75)]
    }

    private var bands: some View {
        GeometryReader { frame in
            let half = frame.size.height / 2
            ZStack(alignment: .topLeading) {
                LinearGradient(colors: baseColors,
                               startPoint: .top, endPoint: .bottom)
                if let accent = paceAccent {
                    LinearGradient(colors: [accent.opacity(0.43), accent.opacity(0.28)],
                                   startPoint: .top, endPoint: .bottom)
                }
                if let pace, highContrastBands {
                    contrastBars(pace, width: frame.size.width, half: half)
                } else if let pace {
                    LinearGradient(colors: paceAccent == nil && !monochrome ? brand.colors : usedColors,
                                   startPoint: .topLeading, endPoint: .bottomTrailing)
                        .frame(width: frame.size.width * pace.used, height: half)
                    LinearGradient(colors: paceAccent.map { [$0.opacity(0.22), $0.opacity(0.38)] }
                                        ?? [.white.opacity(0.18), .white.opacity(0.36)],
                                   startPoint: .top, endPoint: .bottom)
                        .frame(width: frame.size.width * pace.elapsed, height: half)
                        .offset(y: half)
                }
                Rectangle().fill(monochrome ? .white.opacity(0.2) : .black.opacity(highContrastBands ? 0.82 : 0.25))
                    .frame(height: highContrastBands ? 1 : 0.5).offset(y: half - (highContrastBands ? 0.5 : 0))
            }
        }
        .opacity(stale ? 0.65 : 1)
    }

    private var elapsedTrackBackground: Color {
        if monochrome { return .white.opacity(0.08) }
        if paceAccent != nil { return .black.opacity(0.20) }
        return Color(red: 0.06, green: 0.10, blue: 0.17)
    }

    private func contrastBars(_ pace: PacePill, width: CGFloat, half: CGFloat) -> some View {
        // Leave room for the label and the leading tick, even in a 10-point menu bar row.
        let start = max(12.5, half * 1.9)
        // The end stays clear of the capsule's curve, so a mark at 100% is drawn whole.
        let trackWidth = max(0, width - start - half * 0.9)
        return ZStack(alignment: .topLeading) {
            elapsedTrackBackground
                .frame(width: width, height: half)
                .offset(y: half)
            LinearGradient(colors: usedColors,
                           startPoint: .top, endPoint: .bottom)
                .frame(width: trackWidth * pace.used, height: half)
                .offset(x: start)
            elapsedTrack(fraction: pace.elapsed, width: trackWidth, height: half)
                .offset(x: start, y: half)
            // Drawn over both halves so each mark can reach a little past the divider.
            let reach = half * Self.tickReach
            tick(at: start + trackWidth * pace.used, half: half)
                .frame(height: half + reach)
            tick(at: start + trackWidth * pace.elapsed, half: half)
                .frame(height: half + reach)
                .offset(y: half - reach)
        }
    }

    /// How far a mark reaches into the other half, as a share of the half's height.
    static let tickReach: CGFloat = 0.45

    /// Mark width for a pill whose halves are `half` points high.
    static func tickWidth(half: CGFloat) -> CGFloat { max(3, half * 0.42) }

    /// Left edge of a mark centred on `x`, kept inside the pill's first and last points.
    static func tickOffset(centeredAt x: CGFloat, width: CGFloat) -> CGFloat {
        max(0, x - width / 2)
    }

    /// Amber, unlike the white label, so a mark next to a digit doesn't read as part of the text.
    private static let tickColor = Color(red: 1, green: 0.80, blue: 0.24)

    /// The current value of one half: a bright bar with a dark rim, readable over any fill,
    /// including at the ends of the track where the fill's own edge disappears.
    private func tick(at x: CGFloat, half: CGFloat) -> some View {
        let width = Self.tickWidth(half: half)
        let rim = max(0.75, width * 0.2)
        return Rectangle()
            .fill(monochrome ? Color.white : Self.tickColor)
            .frame(width: width)
            .padding(.horizontal, rim)
            .background(Color.black.opacity(monochrome ? 0.6 : 0.85))
            .offset(x: Self.tickOffset(centeredAt: x, width: width + rim * 2))
    }

    private func elapsedTrack(fraction: Double, width: CGFloat, height: CGFloat) -> some View {
        let fillWidth = width * fraction
        let edge = monochrome || paceAccent != nil ? Color.white.opacity(0.8) : Color(red: 0.70, green: 0.94, blue: 1)
        let colors: [Color]
        if monochrome {
            colors = [.white.opacity(0.22), .white.opacity(0.41)]
        } else if let accent = paceAccent {
            colors = [accent.opacity(0.20), accent.opacity(0.42)]
        } else {
            colors = [Color(red: 0.13, green: 0.44, blue: 0.64), Color(red: 0.24, green: 0.72, blue: 0.88)]
        }
        return LinearGradient(colors: colors, startPoint: .top, endPoint: .bottom)
            .frame(width: fillWidth, height: height)
            .overlay(alignment: .bottom) {
                Rectangle().fill(edge).frame(height: 1)
            }
            .opacity(fillWidth > 0 ? 1 : 0)
    }
}
