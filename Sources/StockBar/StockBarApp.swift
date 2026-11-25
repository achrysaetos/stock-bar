import AppKit
import ServiceManagement
import SwiftUI

@main
enum StockBarApp {
    @MainActor
    static func main() {
        let app = NSApplication.shared
        let delegate = AppDelegate()
        app.delegate = delegate
        app.setActivationPolicy(.accessory)
        // NSApplication holds its delegate weakly, and Swift may release a local after its last use.
        withExtendedLifetime(delegate) { app.run() }
    }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSPopoverDelegate {
    private let store = Store()
    private let popover = NSPopover()
    private var statusItem: NSStatusItem!
    private var outsideClickMonitor: Any?

    func applicationDidFinishLaunching(_ notification: Notification) {
        popover.behavior = .transient
        popover.delegate = self

        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        statusItem.button?.target = self
        statusItem.button?.action = #selector(statusItemClicked)
        statusItem.button?.sendAction(on: [.leftMouseUp, .rightMouseUp])
        renderStatusItem()

        NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didWakeNotification, object: nil, queue: .main
        ) { [store] _ in
            MainActor.assumeIsolated { store.refresh() }
        }
        store.start()
    }

    /// Redraws whenever a store property read here changes. Each fetch round writes `lastRound`, so
    /// staleness and market hours are rechecked at least that often.
    private func renderStatusItem() {
        withObservationTracking {
            guard let button = statusItem.button else { return }
            _ = store.lastRound
            let entry = store.entries[store.pinned]
            if let entry, let quote = entry.quote {
                let now = Date.now
                let open = quote.isOpen(at: now)
                let stale = entry.isStale(at: now)
                let image = StatusImage.image(for: quote, dimmed: !open || stale)
                let summary = Format.summary(quote, open: open, stale: stale)
                image.accessibilityDescription = summary
                button.title = ""
                button.image = image
                button.toolTip = summary
            } else {
                button.image = nil
                button.title = entry?.error == nil ? "Stock Bar …" : "\(store.pinned) unavailable"
                button.toolTip = entry?.error?.message
            }
        } onChange: { [weak self] in
            Task { @MainActor in self?.renderStatusItem() }
        }
    }

    @objc private func statusItemClicked() {
        guard NSApp.currentEvent?.type == .rightMouseUp else { return togglePopover() }
        popover.performClose(nil)
        statusItem.menu = menu()
        statusItem.button?.performClick(nil)
        statusItem.menu = nil
    }

    private func togglePopover() {
        guard let button = statusItem.button else { return }
        if popover.isShown {
            popover.performClose(nil)
        } else {
            store.refresh(ifOlderThan: 60)
            // Built per opening and dropped on close, so a hidden panel never re-lays itself out on
            // every fetch round.
            let controller = NSHostingController(rootView: PanelView(store: store))
            controller.sizingOptions = .preferredContentSize
            popover.contentViewController = controller
            popover.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
            popover.contentViewController?.view.window?.makeKey()
            // .transient alone stops working after a context menu inside the panel: the menu takes key
            // focus and AppKit never hands it back to the panel of an app that isn't active.
            outsideClickMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] _ in
                MainActor.assumeIsolated { self?.popover.performClose(nil) }
            }
        }
    }

    func popoverDidClose(_ notification: Notification) {
        outsideClickMonitor.map(NSEvent.removeMonitor)
        outsideClickMonitor = nil
        popover.contentViewController = nil
    }

    private func menu() -> NSMenu {
        let menu = NSMenu()
        menu.addItem(withTitle: "Refresh", action: #selector(refresh), keyEquivalent: "").target = self
        let login = menu.addItem(withTitle: "Open at Login", action: #selector(toggleLogin), keyEquivalent: "")
        login.target = self
        login.state = SMAppService.mainApp.status == .enabled ? .on : .off
        menu.addItem(.separator())
        menu.addItem(withTitle: "Quit Stock Bar", action: #selector(quit), keyEquivalent: "q").target = self
        return menu
    }

    @objc private func refresh() { store.refresh() }

    @objc private func toggleLogin() {
        let service = SMAppService.mainApp
        try? service.status == .enabled ? service.unregister() : service.register()
    }

    // A custom action instead of NSApplication.terminate(_:): macOS 26 adds a symbol to menu items
    // whose action it recognizes as Quit.
    @objc private func quit() {
        NSApplication.shared.terminate(nil)
    }
}
