import SwiftUI
import SubScribeCore

@main
struct SubScribeApp: App {
    @StateObject private var store: UsageStore
    @StateObject private var scheduler: PollScheduler
    @StateObject private var licensing: LicensingService

    init() {
        let store = UsageStore()
        let scheduler = PollScheduler(store: store)
        let licensing = LicensingService()
        _store = StateObject(wrappedValue: store)
        _scheduler = StateObject(wrappedValue: scheduler)
        _licensing = StateObject(wrappedValue: licensing)
        // The polling loop must run regardless of whether the menu is open;
        // MenuBarExtra content only exists while the dropdown is shown.
        Task { @MainActor in
            scheduler.start()
            await licensing.revalidateIfNeeded()
        }
    }

    var body: some Scene {
        MenuBarExtra {
            MenuContentView(store: store, licensing: licensing)
        } label: {
            if licensing.state == .trialExpired {
                Image(systemName: "lock")
                    .imageScale(.small)
            } else {
                StatusIconView(store: store)
            }
        }
        .menuBarExtraStyle(.window)

        Window("Providers", id: "providers") {
            ProvidersSettingsView(store: store)
        }
        .windowResizability(.contentSize)
    }
}
