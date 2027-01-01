import SwiftUI
import UI

@main
struct InkwellApp: App {
    init() {
        CrashReports.shared.start()
    }

    var body: some Scene {
        WindowGroup {
            RootView(version: Self.version)
        }
    }

    private static var version: String {
        let info = Bundle.main.infoDictionary
        let short = info?["CFBundleShortVersionString"] as? String ?? "?"
        let build = info?["CFBundleVersion"] as? String ?? "?"
        return "\(short) (\(build))"
    }
}
