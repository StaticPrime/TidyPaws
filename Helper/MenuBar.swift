import AppKit
import TidyPawsKit

/// The broom in the menu bar. A click opens the panel (`MonitorPanelView`) with how the Mac stands and what it's doing,
/// whose tiles open their details (`MonitorDetailView`) beside it; a right-click, or a Control-click, the menu.
@MainActor
final class MenuBar: NSObject {
    private let core: HelperCore
    private let monitor: MonitorModel
    private var item: NSStatusItem?
    /// The broom's look last drawn: the button is only touched when it changes.
    private var shown: String?
    private lazy var panel = PanelWindow(content: { [unowned self] in
        PanelHostingController.make(MonitorPanelView(monitor: monitor))
    }, side: { [unowned self] in
        PanelHostingController.make(MonitorDetailView(monitor: monitor))
    })
    var onCheckForUpdates: () -> Void = {}

    init(core: HelperCore, monitor: MonitorModel) {
        self.core = core
        self.monitor = monitor
        super.init()
        panel.onOpen = { [weak self] in self?.monitor.panelOpened() }
        panel.onClose = { [weak self] in
            self?.item?.button?.highlight(false)
            self?.monitor.panelClosed()
        }
        panel.onSideEscape = { [weak self] in self?.monitor.detail = nil }
        monitor.onDetail = { [weak self] section in
            if section == nil { self?.panel.closeSide() } else { self?.panel.showSide() }
        }
        monitor.onOpen = { [weak self] page in
            self?.closePanel()
            HelperDelegate.open(page)
        }
        monitor.onCheckForUpdates = { [weak self] in
            self?.closePanel()
            self?.onCheckForUpdates()
        }
        monitor.onAbout = { [weak self] in
            self?.closePanel()
            AboutWindowController.show()
        }
    }

    func refresh(visible: Bool) {
        guard visible else {
            // The panel a notification opened while the broom is hidden stays open.
            if let item {
                closePanel()
                NSStatusBar.system.removeStatusItem(item)
            }
            item = nil
            shown = nil
            return
        }
        let item = self.item ?? make()
        self.item = item
        let description = core.work.map { $0.kind == .scanning ? "TidyPaws: scanning" : "TidyPaws: cleaning" } ?? "TidyPaws"
        if shown != description {
            shown = description
            item.button?.image = BroomIcon.image(busy: core.isWorking, description: description)
            item.button?.toolTip = description
        }
    }

    private func make() -> NSStatusItem {
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        item.button?.target = self
        item.button?.action = #selector(clicked)
        item.button?.sendAction(on: [.leftMouseUp, .rightMouseUp])
        item.button?.setAccessibilityTitle("TidyPaws")
        return item
    }

    @objc private func clicked() {
        let event = NSApp.currentEvent
        if event?.type == .rightMouseUp || event?.modifierFlags.contains(.control) == true { return showMenu() }
        if panel.isOpen {
            closePanel()
        } else {
            showPanel()
        }
    }

    /// Opens the panel under the broom, or at the top right of the screen while the broom is hidden: a notification
    /// about memory or a device's battery opens it too.
    func showPanel() {
        guard !panel.isOpen else { return }
        core.refreshAccess()
        monitor.scrollHeight = min(640, PanelWindow.room(on: item?.button?.window?.screen) - 110)
        panel.show(under: item?.button)
        // Once the click that opened it is done with the button, which would take its highlight away.
        DispatchQueue.main.async { [weak self] in
            if self?.panel.isOpen == true { self?.item?.button?.highlight(true) }
        }
    }

    func closePanel() {
        panel.close()
    }

    private func showMenu() {
        closePanel()
        let menu = NSMenu()
        menu.addItem(withTitle: "Open TidyPaws", action: #selector(openApp), keyEquivalent: "").target = self
        menu.addItem(.separator())
        menu.addItem(withTitle: "Check for Updates…", action: #selector(checkForUpdates), keyEquivalent: "").target = self
        menu.addItem(withTitle: "Settings…", action: #selector(settings), keyEquivalent: "").target = self
        menu.addItem(withTitle: "About TidyPaws", action: #selector(about), keyEquivalent: "").target = self
        // Attached only for this click, which leaves the left click for the panel.
        item?.menu = menu
        item?.button?.performClick(nil)
        item?.menu = nil
    }

    @objc private func openApp() { HelperDelegate.open("tidyup") }
    @objc private func checkForUpdates() { onCheckForUpdates() }
    @objc private func settings() { HelperDelegate.open("settings") }
    @objc private func about() { AboutWindowController.show() }
}
