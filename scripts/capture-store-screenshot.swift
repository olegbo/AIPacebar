import AppKit
import UsageCore

@main @MainActor
struct CaptureStoreScreenshot {
    static func main() throws {
        guard CommandLine.arguments.count == 4,
              let icon = NSImage(contentsOfFile: CommandLine.arguments[1]),
              let language = AppLanguage(rawValue: CommandLine.arguments[3]) else {
            throw CocoaError(.fileReadNoSuchFile)
        }
        _ = NSApplication.shared
        let actions = PreviewActions()
        let view = StoreWelcomeView(icon: icon, target: actions, demo: #selector(PreviewActions.noop),
                                    codex: #selector(PreviewActions.noop), claude: #selector(PreviewActions.noop),
                                    language: language)
        let window = NSWindow(contentRect: view.bounds, styleMask: [.titled], backing: .buffered, defer: true)
        window.contentView = view
        view.layoutSubtreeIfNeeded()
        guard let bitmap = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 1280, pixelsHigh: 800,
                                           bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                                           colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0) else {
            throw CocoaError(.fileWriteUnknown)
        }
        bitmap.size = view.bounds.size
        view.cacheDisplay(in: view.bounds, to: bitmap)
        guard let jpeg = bitmap.representation(using: .jpeg, properties: [.compressionFactor: 0.96]) else {
            throw CocoaError(.fileWriteUnknown)
        }
        try jpeg.write(to: URL(fileURLWithPath: CommandLine.arguments[2]))
    }
}

private final class PreviewActions: NSObject {
    @objc func noop() {}
}
