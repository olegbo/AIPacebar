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
                for exception in event.exceptions ?? [] {
                    exception.value = exception.type
                }
                return event
            }
        }
    }
}
#endif
