#if AIPACEBAR_APP_STORE
import AppKit
import UsageCore

@MainActor
final class StoreWelcomeView: NSView {
    private let language: AppLanguage
    private let codexButton: NSButton
    private let claudeButton: NSButton

    /// A signed-in Codex gets a disabled "connected" button instead of a second sign-in offer.
    /// The Claude button stays enabled: a stored folder may have stopped working (moved,
    /// permission revoked), and choosing it again is the only fix.
    func update(inDemo: Bool, codexConnected: Bool, claudeConnected: Bool) {
        codexButton.title = codexConnected
            ? language.text("Codex Connected", "Codex подключён") : language.text("Sign in to Codex…", "Войти в Codex…")
        claudeButton.title = claudeConnected
            ? language.text("Change Claude Folder…", "Сменить папку Claude…") : language.text("Connect Claude…", "Подключить Claude…")
        codexButton.isEnabled = !inDemo && !codexConnected
        claudeButton.isEnabled = !inDemo
    }

    init(icon: NSImage, target: AnyObject, demo: Selector, codex: Selector, claude: Selector,
         language: AppLanguage = .current) {
        self.language = language
        codexButton = NSButton(title: language.text("Sign in to Codex…", "Войти в Codex…"), target: target, action: codex)
        claudeButton = NSButton(title: language.text("Connect Claude…", "Подключить Claude…"), target: target, action: claude)
        super.init(frame: NSRect(x: 0, y: 0, width: 640, height: 400))
        appearance = NSAppearance(named: .aqua)

        let image = NSImageView(image: icon)
        image.imageScaling = .scaleProportionallyUpOrDown
        let name = label("AIPacebar", size: 32, weight: .bold)
        let tagline = label(language.text("Weekly limits in the menu bar", "Недельные лимиты в строке меню"), size: 15, color: .secondaryLabelColor)
        let card = StoreExampleCard(language: language)
        let description = label(language.text("Try the demo without signing in, or connect a provider.", "Откройте демо без входа или подключите свой источник."), size: 14)
        let demoButton = NSButton(title: language.text("Open Demo", "Открыть демо"), target: target, action: demo)
        demoButton.keyEquivalent = "\r"
        let actions = NSStackView(views: [demoButton, codexButton, claudeButton])
        actions.orientation = .horizontal
        actions.spacing = 12
        for view in [image, name, tagline, card, description, actions] {
            view.translatesAutoresizingMaskIntoConstraints = false
            addSubview(view)
        }
        NSLayoutConstraint.activate([
            image.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 32),
            image.topAnchor.constraint(equalTo: topAnchor, constant: 24),
            image.widthAnchor.constraint(equalToConstant: 62),
            image.heightAnchor.constraint(equalToConstant: 62),
            name.leadingAnchor.constraint(equalTo: image.trailingAnchor, constant: 12),
            name.topAnchor.constraint(equalTo: image.topAnchor, constant: 2),
            tagline.leadingAnchor.constraint(equalTo: name.leadingAnchor),
            tagline.topAnchor.constraint(equalTo: name.bottomAnchor, constant: 3),
            card.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 36),
            card.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -36),
            card.topAnchor.constraint(equalTo: image.bottomAnchor, constant: 16),
            card.heightAnchor.constraint(equalToConstant: 176),
            description.leadingAnchor.constraint(equalTo: card.leadingAnchor),
            description.topAnchor.constraint(equalTo: card.bottomAnchor, constant: 22),
            actions.leadingAnchor.constraint(equalTo: card.leadingAnchor),
            actions.topAnchor.constraint(equalTo: description.bottomAnchor, constant: 14)
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { nil }

    override func draw(_ dirtyRect: NSRect) {
        NSColor(calibratedRed: 0.965, green: 0.972, blue: 0.985, alpha: 1).setFill()
        bounds.fill()
    }

    private func label(_ text: String, size: CGFloat, weight: NSFont.Weight = .regular,
                       color: NSColor = .labelColor) -> NSTextField {
        let value = NSTextField(labelWithString: text)
        value.font = .systemFont(ofSize: size, weight: weight)
        value.textColor = color
        return value
    }
}

@MainActor
private final class StoreExampleCard: NSView {
    private let language: AppLanguage

    init(language: AppLanguage) {
        self.language = language
        super.init(frame: .zero)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { nil }

    override var isFlipped: Bool { true }

    override func draw(_ dirtyRect: NSRect) {
        let plate = NSBezierPath(roundedRect: bounds.insetBy(dx: 0.5, dy: 0.5), xRadius: 16, yRadius: 16)
        NSColor.white.setFill()
        plate.fill()
        NSColor(calibratedWhite: 0.88, alpha: 1).setStroke()
        plate.stroke()

        text(language.text("EXAMPLE · WEEKLY LIMIT", "ПРИМЕР · НЕДЕЛЬНЫЙ ЛИМИТ"), x: 22, y: 18, size: 11, weight: .semibold, color: .secondaryLabelColor)
        row("Claude", fraction: 0.67, overPace: true, y: 51)
        row("Codex", fraction: 0.31, overPace: false, y: 95)
        text(language.text("The white marker shows how much work time has passed.", "Белая отметка показывает, сколько рабочего времени прошло."), x: 22, y: 142,
             size: 13, weight: .regular, color: .secondaryLabelColor)
    }

    private func row(_ name: String, fraction: Double, overPace: Bool, y: CGFloat) {
        text(name, x: 22, y: y + 2, size: 15, weight: .semibold, color: .labelColor)
        let track = NSRect(x: 112, y: y, width: bounds.width - 195, height: 24)
        NSGraphicsContext.saveGraphicsState()
        let pill = NSBezierPath(roundedRect: track, xRadius: 12, yRadius: 12)
        pill.addClip()
        NSColor(calibratedRed: 0.135, green: 0.15, blue: 0.215, alpha: 1).setFill()
        track.fill()
        (overPace ? NSColor.systemOrange : .systemBlue).setFill()
        NSRect(x: track.minX, y: y, width: track.width * fraction, height: track.height).fill()
        NSColor.white.setFill()
        NSRect(x: track.minX + track.width * 0.52, y: y, width: 2, height: track.height).fill()
        NSGraphicsContext.restoreGraphicsState()
        text("\(Int(fraction * 100))%", x: bounds.width - 67, y: y + 2, size: 15,
             weight: .medium, color: .labelColor)
    }

    private func text(_ value: String, x: CGFloat, y: CGFloat, size: CGFloat, weight: NSFont.Weight, color: NSColor) {
        (value as NSString).draw(at: NSPoint(x: x, y: y),
                                withAttributes: [.font: NSFont.systemFont(ofSize: size, weight: weight),
                                                 .foregroundColor: color])
    }
}
#endif
