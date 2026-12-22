import SwiftUI

@main
struct RelayiOSApp: App {
    @State private var store: RelayAppStore

    init() {
        let args = ProcessInfo.processInfo.arguments
        let appStore = RelayAppStore()
        // Launch flags for automated UI/screenshot verification
        if args.contains("-relay-demo") {
            appStore.enterDemoWorkspace(switchTab: false)
        }
        if let tabIdx = args.firstIndex(of: "-relay-tab"), tabIdx + 1 < args.count {
            if let tab = MainTab(rawValue: args[tabIdx + 1]) {
                appStore.selectedTab = tab
            }
        }
        if args.contains("-relay-open-terminal"), let first = appStore.sessions.first {
            appStore.activeSessionID = first.id
        }
        _store = State(initialValue: appStore)
    }

    var body: some Scene {
        WindowGroup {
            RootNavigationView(store: store)
        }
    }
}
