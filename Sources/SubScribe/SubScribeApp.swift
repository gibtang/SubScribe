import SwiftUI
import SubScribeCore

/// Single instances shared by the status item, the dropdown, and the
/// Providers window — two UsageStores would double-poll every provider.
@MainActor
enum AppCore {
    static let store = UsageStore()
    static let scheduler = PollScheduler(store: store)
    static let licensing = LicensingService()
}

@main
struct SubScribeApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @StateObject private var store: UsageStore
    @StateObject private var scheduler: PollScheduler
    @StateObject private var licensing: LicensingService

    init() {
        _store = StateObject(wrappedValue: AppCore.store)
        _scheduler = StateObject(wrappedValue: AppCore.scheduler)
        _licensing = StateObject(wrappedValue: AppCore.licensing)
        // The polling loop must run regardless of whether the menu is open;
        // the dropdown's content view only exists while the popover is shown.
        Task { @MainActor in
            AppCore.scheduler.start()
            await AppCore.licensing.revalidateIfNeeded()
        }
    }

    var body: some Scene {
        // Scene stub so SwiftUI keeps the process alive; the app's real
        // face is the status item. The Providers window is a plain NSWindow
        // owned by StatusItemController (SwiftUI scene windows misbehave
        // when hidden and reopened from a menu-bar context).
        Settings { EmptyView() }
    }
}
