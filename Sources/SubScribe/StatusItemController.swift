import AppKit
import Combine
import SwiftUI
import SubScribeCore

// MARK: - Close-menu environment

/// MenuBarExtra's \.dismiss replacement: the popover injects a closure,
/// MenuContentView closes through it.
private struct CloseMenuKey: EnvironmentKey {
    static let defaultValue: (() -> Void)? = nil
}

private struct OpenProvidersKey: EnvironmentKey {
    static let defaultValue: (() -> Void)? = nil
}

extension EnvironmentValues {
    var closeMenu: (() -> Void)? {
        get { self[CloseMenuKey.self] }
        set { self[CloseMenuKey.self] = newValue }
    }

    /// \.openWindow replacement: the popover has no scene environment, so
    /// the status item injects its own show-settings-window action.
    var openProviders: (() -> Void)? {
        get { self[OpenProvidersKey.self] }
        set { self[OpenProvidersKey.self] = newValue }
    }
}

// MARK: - Status item controller

/// Owns the menu bar item and the dropdown popover.
///
/// Opening rules:
/// - click toggles (familiar path, closes on click-away only);
/// - hovering the icon for 0.4s opens the dropdown (`openedByHover`);
/// - a hover-opened dropdown closes 0.15s after the pointer leaves both
///   the icon and the panel — sweeping across the bar never opens it,
///   and moving between icon and panel never closes it.
@MainActor
final class StatusItemController: NSObject, NSPopoverDelegate {
    private let store: UsageStore
    private let licensing: LicensingService

    private let statusItem: NSStatusItem
    private let popover = NSPopover()
    private var openedByHover = false
    private var hoverWorkItem: DispatchWorkItem?
    private var closeWorkItem: DispatchWorkItem?
    private var cancellables: Set<AnyCancellable> = []

    private static let hoverDwell: TimeInterval = 0.4
    private static let closeGrace: TimeInterval = 0.15

    init(store: UsageStore, licensing: LicensingService) {
        self.store = store
        self.licensing = licensing
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        super.init()

        popover.behavior = .transient // click-away closes
        popover.animates = true
        if #available(macOS 14.0, *) { popover.hasFullSizeContent = true }
        popover.delegate = self

        let content = MenuContentView(store: store, licensing: licensing)
            .environment(\.closeMenu, { [weak self] in self?.close() })
            .environment(\.openProviders, { [weak self] in self?.showProviders() })
        let hosting = NSHostingController(rootView: content)
        popover.contentViewController = hosting

        guard let button = statusItem.button else { return }
        button.action = #selector(toggleFromClick)
        button.target = self
        updateLabel() // gauge or lock, like the old MenuBarExtra label
        store.objectWillChange
            .receive(on: RunLoop.main) // settle first: objectWillChange fires pre-change
            .sink { [weak self] _ in self?.updateLabel() }
            .store(in: &cancellables)
        licensing.objectWillChange
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in self?.updateLabel() }
            .store(in: &cancellables)
        button.addTrackingArea(NSTrackingArea(
            rect: button.bounds,
            options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect],
            owner: self,
            userInfo: nil
        ))
    }

    deinit {
        hoverWorkItem?.cancel()
        closeWorkItem?.cancel()
    }

    /// Menu bar icon: the same gauge StatusIconView drew, as a button image
    /// (an NSHostingView subview can't drive the button's intrinsic width).
    private func updateLabel() {
        guard let button = statusItem.button else { return }
        if licensing.state == .trialExpired {
            let lock = NSImage(systemSymbolName: "lock", accessibilityDescription: nil)
            lock?.isTemplate = true // adapts to menu bar appearance
            button.image = lock
        } else {
            button.image = StatusIconRenderer.image(worst: store.worstUtilization)
        }
    }

    // MARK: Show/close

    private func show() {
        guard let button = statusItem.button, !popover.isShown else { return }
        // A transient popover in a never-activated LSUIElement app closes
        // the moment it shows; MenuBarExtra activated for us before.
        NSApp.activate(ignoringOtherApps: true)
        // Size from the SwiftUI content (fixed width 360) before showing.
        if let content = popover.contentViewController {
            content.view.layoutSubtreeIfNeeded()
            let fit = content.view.fittingSize
            if fit.width > 1, fit.height > 1 { popover.contentSize = fit }
        }
        popover.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
        // Keyboard shortcuts (⌘R, ⌘Q) need the popover's window key.
        popover.contentViewController?.view.window?.makeKey()
    }

    private func close() {
        hoverWorkItem?.cancel()
        closeWorkItem?.cancel()
        guard popover.isShown else { return }
        popover.performClose(self)
    }

    /// The Providers window, owned here: SwiftUI's scene windows refuse to
    /// reappear once hidden and drift across displays — a plain NSWindow
    /// centered on the clicked screen does exactly what's asked.
    private var providersWindow: NSWindow?

    private func showProviders() {
        NSApp.activate(ignoringOtherApps: true)
        if providersWindow == nil {
            let host = NSHostingController(rootView: ProvidersSettingsView(store: store))
            let window = NSWindow(contentViewController: host)
            window.title = "Providers"
            window.styleMask.insert(.miniaturizable)
            window.isReleasedWhenClosed = false // reused across opens
            let fit = host.view.fittingSize
            if fit.width > 1, fit.height > 1 { window.setContentSize(fit) }
            providersWindow = window
        }
        guard let window = providersWindow else { return }
        if !window.isVisible, let screen = statusItem.button?.window?.screen ?? NSScreen.main {
            window.centerPosition(on: screen)
        }
        window.makeKeyAndOrderFront(nil)
    }
    @objc private func toggleFromClick() {
        closeWorkItem?.cancel()
        hoverWorkItem?.cancel()
        openedByHover = false // click-opened: only click-away closes
        if popover.isShown {
            popover.performClose(self)
        } else {
            show()
        }
    }

    // MARK: Hover lifecycle (tracking-area owner selectors, main thread)

    @objc func mouseEntered(with event: NSEvent) {
        closeWorkItem?.cancel() // coming back cancels a pending close
        guard !popover.isShown else { return }
        let dwell = DispatchWorkItem { [weak self] in
            guard let self, !self.popover.isShown else { return }
            self.openedByHover = true
            self.show()
        }
        hoverWorkItem = dwell
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.hoverDwell, execute: dwell)
    }

    @objc func mouseExited(with event: NSEvent) {
        hoverWorkItem?.cancel()
        guard popover.isShown, openedByHover else { return }
        let grace = DispatchWorkItem { [weak self] in
            guard let self, self.popover.isShown, self.openedByHover else { return }
            if !self.pointerNearDropdown() { self.close() }
        }
        closeWorkItem = grace
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.closeGrace, execute: grace)
    }

    /// Pointer within the icon or the panel? Crossing the icon→panel gap
    /// must not close the dropdown; only leaving the union does.
    private func pointerNearDropdown() -> Bool {
        let pointer = NSEvent.mouseLocation
        if let button = statusItem.button, let window = button.window {
            let frame = window.convertToScreen(button.convert(button.bounds, to: nil))
            if frame.insetBy(dx: -6, dy: -6).contains(pointer) { return true }
        }
        if let panel = popover.contentViewController?.view.window?.frame,
           panel.insetBy(dx: -6, dy: -6).contains(pointer) {
            return true
        }
        return false
    }

    // MARK: NSPopoverDelegate

    func popoverDidClose(_ notification: Notification) {
        openedByHover = false
        hoverWorkItem?.cancel()
        closeWorkItem?.cancel()
    }
}

extension NSWindow {
    /// Center on a specific screen (AppKit's center() ignores screens).
    func centerPosition(on screen: NSScreen) {
        let x = screen.frame.midX - frame.width / 2
        let y = screen.frame.midY - frame.height / 2
        setFrameOrigin(NSPoint(x: x, y: y))
    }
}

// MARK: - App delegate

/// Menu-bar-only app: owns the status item; the Settings scene never
/// auto-opens at launch.
@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private var statusItem: StatusItemController?
    private var launchHiding: Any?

    func applicationDidFinishLaunching(_ notification: Notification) {
        statusItem = StatusItemController(store: AppCore.store, licensing: AppCore.licensing)
        // Launch-time activation (e.g. `open`, Finder) pops the Settings
        // scene open; a menu-bar app shows nothing. Hide it while launching
        // — the guard removes itself, so "Manage Providers…" works after.
        launchHiding = NotificationCenter.default.addObserver(
            forName: NSWindow.didBecomeKeyNotification, object: nil, queue: .main
        ) { [weak self] note in
            guard let window = note.object as? NSWindow,
                  window.title == "SubScribe Settings" else { return }
            window.orderOut(nil)
            if let token = self?.launchHiding {
                NotificationCenter.default.removeObserver(token)
                self?.launchHiding = nil
            }
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 3) { [weak self] in
            if let token = self?.launchHiding {
                NotificationCenter.default.removeObserver(token)
                self?.launchHiding = nil
            }
        }
    }

    /// Menu-bar app: closing (or never showing) the Providers window must
    /// not end the process — the status item lives on and "Manage
    /// Providers…" reopens the window.
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        false
    }
}
