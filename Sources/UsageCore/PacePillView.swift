import SwiftUI
#if AIPACEBAR_PROVIDER_ART && os(macOS)
import AppKit
#endif

/// Shared glass-inspired face for the mobile app, WidgetKit and macOS status images.
public struct PacePillView: View {
    public enum Brand: Sendable {
        case claude, codex

        fileprivate var colors: [Color] {
            switch self {
            case .claude: return [Color(red: 0.93, green: 0.67, blue: 0.57),
                                  Color(red: 217/255, green: 119/255, blue: 87/255),
                                  Color(red: 0.67, green: 0.33, blue: 0.24)]
            case .codex: return [Color(red: 0.62, green: 0.51, blue: 1),
                                 Color(red: 0.40, green: 0.37, blue: 0.89),
                                 Color(red: 0.24, green: 0.50, blue: 0.95)]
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

    public init(brand: Brand, pace: PacePill?, height: CGFloat = 30, monochrome: Bool = false,
                stale: Bool = false, badge: Text? = nil, highContrastBands: Bool = false) {
        self.brand = brand
        self.pace = pace
        self.height = height
        self.monochrome = monochrome
        self.stale = stale
        self.badge = badge
        self.highContrastBands = highContrastBands
    }

    public var body: some View {
        HStack(spacing: height * 0.14) {
            mark.frame(width: height * 0.72, height: height * 0.72)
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
            Text(pace?.label ?? "—")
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
                LinearGradient(colors: [.white.opacity(0.72), .white.opacity(0.22), .white.opacity(0.42)],
                               startPoint: .top, endPoint: .bottom),
                lineWidth: 1
            )
        }
    }

    private var bands: some View {
        GeometryReader { frame in
            let half = frame.size.height / 2
            ZStack(alignment: .topLeading) {
                LinearGradient(colors: monochrome ? [.white.opacity(0.12), .white.opacity(0.03)]
                               : [Color(red: 0.25, green: 0.28, blue: 0.36).opacity(0.8),
                                  Color(red: 0.12, green: 0.14, blue: 0.22).opacity(0.75)],
                               startPoint: .top, endPoint: .bottom)
                if let pace, highContrastBands {
                    contrastBars(pace, width: frame.size.width, half: half)
                } else if let pace {
                    LinearGradient(colors: monochrome ? [.white.opacity(0.58), .white.opacity(0.42)] : brand.colors,
                                   startPoint: .topLeading, endPoint: .bottomTrailing)
                        .frame(width: frame.size.width * pace.used, height: half)
                    LinearGradient(colors: [.white.opacity(0.18), .white.opacity(0.36)],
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

    private func contrastBars(_ pace: PacePill, width: CGFloat, half: CGFloat) -> some View {
        // Give both halves the same axis outside the badge, so even a short fill is visible.
        let start = half * 1.9
        // The end stays clear of the capsule's curve, so a mark at 100% is drawn whole.
        let trackWidth = max(0, width - start - half * 0.9)
        return ZStack(alignment: .topLeading) {
            (monochrome ? Color.white.opacity(0.08) : Color(red: 0.06, green: 0.10, blue: 0.17))
                .frame(width: width, height: half)
                .offset(y: half)
            LinearGradient(colors: monochrome ? [.white.opacity(0.65), .white.opacity(0.5)] : [brand.colors[0], brand.colors[1]],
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
        let edge = monochrome ? Color.white.opacity(0.95) : Color(red: 0.70, green: 0.94, blue: 1)
        let colors: [Color] = monochrome ? [.white.opacity(0.22), .white.opacity(0.41)]
            : [Color(red: 0.13, green: 0.44, blue: 0.64), Color(red: 0.24, green: 0.72, blue: 0.88)]
        return LinearGradient(colors: colors, startPoint: .top, endPoint: .bottom)
            .frame(width: fillWidth, height: height)
            .overlay(alignment: .bottom) {
                Rectangle().fill(edge).frame(height: 1)
            }
            .opacity(fillWidth > 0 ? 1 : 0)
    }

    @ViewBuilder
    private var mark: some View {
        #if AIPACEBAR_PROVIDER_ART && os(macOS)
        providerMark
        #else
        ZStack {
            Circle().fill(monochrome ? .white.opacity(0.2) : Color(red: 0.12, green: 0.14, blue: 0.23))
            Circle().strokeBorder(.white.opacity(0.35), lineWidth: 0.5)
            Image(systemName: brand == .claude ? "bubble.left" : "terminal")
                .font(.system(size: height * 0.43, weight: .semibold))
                .foregroundStyle(monochrome ? .white : brand.colors[0])
                .accessibilityHidden(true)
        }
        #endif
    }

    #if AIPACEBAR_PROVIDER_ART && os(macOS)
    @ViewBuilder
    private var providerMark: some View {
        switch brand {
        case .codex:
            // The original Codex badge bundled by the official ChatGPT desktop app.
            ZStack {
                if let icon = Self.codexIcon {
                    icon.resizable().scaledToFit()
                        .saturation(monochrome ? 0 : 1)
                        .scaleEffect(1.14)
                } else {
                    Image(systemName: "terminal.fill")
                        .resizable().scaledToFit().padding(height * 0.12)
                }
            }
            .clipped()
        case .claude:
            ZStack {
                Circle().fill(monochrome ? .white.opacity(0.2) : Color(red: 0.12, green: 0.14, blue: 0.23))
                Circle().strokeBorder(.white.opacity(0.35), lineWidth: 0.5)
                ClaudeMark()
                    .stroke(monochrome ? .white : brand.colors[0],
                            style: StrokeStyle(lineWidth: max(0.8, height * 0.06), lineCap: .round, lineJoin: .round))
                    .padding(height * 0.13)
            }
        }
    }

    private static let codexIcon: Image? = {
        guard let url = Bundle.main.url(forResource: "CodexProvider", withExtension: "png") else { return nil }
        return NSImage(contentsOf: url).map(Image.init(nsImage:))
    }()
    #endif
}

#if AIPACEBAR_PROVIDER_ART && os(macOS)
private struct ClaudeMark: Shape {
    func path(in rect: CGRect) -> Path {
        func p(_ x: CGFloat, _ y: CGFloat) -> CGPoint {
            CGPoint(x: rect.minX + x * rect.width / 24, y: rect.minY + y * rect.height / 24)
        }
        var path = Path()
        let rays: [(CGFloat, CGFloat)] = [(8.6, 1.9), (14, 1.5), (19.2, 4), (22.5, 8.7), (22.3, 13.7),
                                           (20, 19.2), (15.1, 22.5), (9.9, 22), (4.5, 20), (1.6, 15.6),
                                           (1.5, 10), (3.6, 5)]
        for (x, y) in rays {
            path.move(to: p(12, 12))
            path.addLine(to: p(x, y))
        }
        return path
    }
}
#endif
