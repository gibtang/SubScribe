import SwiftUI
import UsagerCore

@main
struct UsagerApp: App {
    @StateObject private var store: UsageStore
    @StateObject private var scheduler: PollScheduler

    init() {
        let store = UsageStore()
        let scheduler = PollScheduler(store: store)
        _store = StateObject(wrappedValue: store)
        _scheduler = StateObject(wrappedValue: scheduler)
        // The polling loop must run regardless of whether the menu is open;
        // MenuBarExtra content only exists while the dropdown is shown.
        Task { @MainActor in
            scheduler.start()
        }
    }

    var body: some Scene {
        MenuBarExtra {
            MenuContentView(store: store)
        } label: {
            StatusIconView(store: store)
        }
        .menuBarExtraStyle(.window)
    }
}
