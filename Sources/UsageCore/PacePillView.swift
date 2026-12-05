import SwiftUI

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

    public init(brand: Brand, pace: PacePill?, height: CGFloat = 30, monochrome: Bool = false, stale: Bool = false) {
        self.brand = brand
        self.pace = pace
        self.height = height
        self.monochrome = monochrome
        self.stale = stale
    }

    public var body: some View {
        HStack(spacing: height * 0.14) {
            mark.frame(width: height * 0.72, height: height * 0.72)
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
                if let pace {
                    LinearGradient(colors: monochrome ? [.white.opacity(0.58), .white.opacity(0.42)] : brand.colors,
                                   startPoint: .topLeading, endPoint: .bottomTrailing)
                        .frame(width: frame.size.width * pace.used, height: half)
                    LinearGradient(colors: [.white.opacity(0.18), .white.opacity(0.36)],
                                   startPoint: .top, endPoint: .bottom)
                        .frame(width: frame.size.width * pace.elapsed, height: half)
                        .offset(y: half)
                }
                Rectangle().fill(monochrome ? .white.opacity(0.2) : .black.opacity(0.25))
                    .frame(height: 0.5).offset(y: half)
            }
        }
        .opacity(stale ? 0.65 : 1)
    }

    private var mark: some View {
        ZStack {
            Circle().fill(monochrome ? .white.opacity(0.2) : Color(red: 0.12, green: 0.14, blue: 0.23))
            Circle().strokeBorder(.white.opacity(0.35), lineWidth: 0.5)
            ProviderMark(brand: brand)
                .stroke(monochrome ? .white : brand.colors[0],
                        style: StrokeStyle(lineWidth: max(0.8, height * 0.06), lineCap: .round, lineJoin: .round))
                .padding(height * 0.13)
        }
    }
}

/// The two provider marks from the approved small-size mockup.
private struct ProviderMark: Shape {
    let brand: PacePillView.Brand

    func path(in rect: CGRect) -> Path {
        func p(_ x: CGFloat, _ y: CGFloat) -> CGPoint {
            CGPoint(x: rect.minX + x * rect.width / 24, y: rect.minY + y * rect.height / 24)
        }
        var path = Path()
        switch brand {
        case .claude:
            let rays: [(CGFloat, CGFloat)] = [(8.6, 1.9), (14, 1.5), (19.2, 4), (22.5, 8.7), (22.3, 13.7),
                                               (20, 19.2), (15.1, 22.5), (9.9, 22), (4.5, 20), (1.6, 15.6),
                                               (1.5, 10), (3.6, 5)]
            for (x, y) in rays {
                path.move(to: p(12, 12))
                path.addLine(to: p(x, y))
            }
        case .codex:
            path.move(to: p(7, 20))
            path.addCurve(to: p(4.7, 9.7), control1: p(0.5, 20), control2: p(0, 12.2))
            path.addCurve(to: p(12.4, 5.4), control1: p(5.2, 5.4), control2: p(9.1, 3.5))
            path.addCurve(to: p(18.9, 9.7), control1: p(16, 4), control2: p(18.7, 6.4))
            path.addCurve(to: p(17.3, 20), control1: p(25, 12), control2: p(23, 20))
            path.closeSubpath()
            path.move(to: p(7.5, 10.8))
            path.addLine(to: p(10.5, 13.2))
            path.addLine(to: p(7.5, 15.6))
            path.move(to: p(13, 15.6))
            path.addLine(to: p(16.5, 15.6))
        }
        return path
    }
}
