import AppKit

MainActor.assumeIsolated {
    let app = NSApplication.shared
    #if AIPACEBAR_APP_STORE
    StoreCrashReporting.start()
    #endif
    let delegate = AppDelegate()
    app.delegate = delegate
    app.setActivationPolicy(.accessory)
    app.run()
}
