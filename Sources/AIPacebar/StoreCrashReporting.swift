#if AIPACEBAR_APP_STORE
import Foundation
import Sentry

enum StoreCrashReporting {
    static func start() {
        guard let dsn = Bundle.main.object(forInfoDictionaryKey: "AIPacebarSentryDSN") as? String,
              !dsn.isEmpty else { return }

        SentrySDK.start { options in
            options.dsn = dsn
            options.environment = "mac-app-store"
            options.sendDefaultPii = false
            options.enableAutoSessionTracking = false
            options.enableAppHangTracking = false
            options.enableSwizzling = false
            options.enableMemoryIntrospection = false
            options.maxBreadcrumbs = 0
            options.tracesSampleRate = 0
            options.beforeSend = { event in
                event.user = nil
                event.request = nil
                event.serverName = nil
                event.context = nil
                event.breadcrumbs = nil
                event.message = nil
                event.extra = nil
                event.tags = nil
                for exception in event.exceptions ?? [] {
                    exception.value = exception.type
                    exception.mechanism?.desc = nil
                    exception.mechanism?.data = nil
                    stripPaths(exception.stacktrace)
                }
                for thread in event.threads ?? [] {
                    stripPaths(thread.stacktrace)
                }
                // Image paths can run through the home folder and so carry the account name.
                // Symbolication uses the image's debug ID and address, not its path.
                for image in event.debugMeta ?? [] {
                    image.codeFile = image.codeFile.map(lastPathComponent)
                }
                return event
            }
        }
    }

    private static func stripPaths(_ stacktrace: SentryStacktrace?) {
        for frame in stacktrace?.frames ?? [] {
            frame.package = frame.package.map(lastPathComponent)
            // A source path from a local build runs through the builder's home folder.
            frame.fileName = frame.fileName.map(lastPathComponent)
        }
    }

    private static func lastPathComponent(_ path: String) -> String {
        (path as NSString).lastPathComponent
    }
}
#endif
