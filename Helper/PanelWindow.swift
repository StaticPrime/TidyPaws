import AppKit
import SwiftUI

/// The broom's panel in a floating window of glass of its own, as GuardDog's is: it hangs just under the broom, over
/// other windows on every Space, and takes clicks without bringing TidyPaws Helper forward. A click anywhere else, Esc,
/// or the broom again closes it. It grows and shrinks with what it shows, its top staying under the menu bar.
@MainActor
final class PanelWindow: NSObject, NSWindowDelegate {
    private(set) var window: NSPanel?
    private let content: () -> NSViewController
    private var outsideClicks: Any?
    private var ownClicks: Any?
    /// The window of the button it hangs from: clicks there are the button's to answer.
    private weak var anchorWindow: NSWindow?
    var onOpen: () -> Void = {}
    var onClose: () -> Void = {}

    /// How far the panel is from the menu bar, and from the screen's edge.
    static let gap: CGFloat = 5
    static let margin: CGFloat = 8
    static let identifier = NSUserInterfaceItemIdentifier("TidyPawsPanel")

    init(content: @escaping () -> NSViewController) {
        self.content = content
    }

    var isOpen: Bool { window?.isVisible == true }

    /// Opens under `button`, or at the top right of the main screen without one.
    func show(under button: NSStatusBarButton?) {
        let panel = window ?? makeWindow()
        window = panel
        anchorWindow = button?.window
        place(panel, under: button)
        panel.orderFrontRegardless()
        // Key, so Esc closes it, without bringing TidyPaws Helper forward.
        panel.makeKey()
        watchClicks()
        onOpen()
    }

    func close() {
        guard let window, window.isVisible else { return }
        window.orderOut(nil)
        stopWatchingClicks()
        onClose()
    }

    /// The room below the menu bar the panel may take, so it never runs off the bottom of the screen.
    static func room(on screen: NSScreen?) -> CGFloat {
        guard let screen = screen ?? NSScreen.main else { return 600 }
        return screen.visibleFrame.height - gap - margin
    }

    private func place(_ panel: NSPanel, under button: NSStatusBarButton?) {
        let size = panel.frame.size
        let screen = button?.window?.screen ?? NSScreen.main ?? NSScreen.screens.first
        guard let visible = screen?.visibleFrame else { return }
        var x = visible.maxX - size.width - Self.margin
        if let button, let buttonWindow = button.window {
            let frame = buttonWindow.convertToScreen(button.convert(button.bounds, to: nil))
            // Lined up with the broom's left edge, as menu bar menus are, and kept on the screen.
            x = min(max(frame.minX - 8, visible.minX + Self.margin), visible.maxX - size.width - Self.margin)
        }
        panel.setFrameTopLeftPoint(NSPoint(x: x, y: visible.maxY - Self.gap))
    }

    private func makeWindow() -> NSPanel {
        let controller = content()
        let size = controller.view.fittingSize
        let panel = FloatingPanel(contentRect: NSRect(origin: .zero, size: size),
                                  styleMask: [.titled, .closable, .fullSizeContentView, .nonactivatingPanel,
                                              .utilityWindow],
                                  backing: .buffered, defer: false)
        panel.identifier = Self.identifier
        panel.title = "TidyPaws"
        panel.titleVisibility = .hidden
        panel.wearGlass()
        panel.isMovable = false
        panel.isMovableByWindowBackground = false
        panel.level = .popUpMenu
        panel.isFloatingPanel = true
        panel.hidesOnDeactivate = false
        panel.becomesKeyOnlyIfNeeded = true
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient, .ignoresCycle]
        panel.isReleasedWhenClosed = false
        panel.isRestorable = false
        panel.animationBehavior = .utilityWindow
        panel.hasShadow = true
        for button in [NSWindow.ButtonType.closeButton, .miniaturizeButton, .zoomButton] {
            panel.standardWindowButton(button)?.isHidden = true
        }
        panel.onEscape = { [weak self] in self?.close() }
        panel.delegate = self
        panel.contentViewController = controller
        if size.width > 0, size.height > 0 { panel.setContentSize(size) }
        if let host = controller as? PanelHostingController {
            host.onSize = { [weak panel] size in
                guard let panel, size.width > 0, size.height > 0 else { return }
                let content = panel.contentRect(forFrameRect: panel.frame)
                let next = NSRect(x: content.minX, y: content.maxY - size.height, width: size.width, height: size.height)
                panel.setFrame(panel.frameRect(forContentRect: next), display: true)
            }
        }
        return panel
    }

    /// Clicks in other apps close it, as a menu's do; so do clicks in the Helper's other windows, but not the broom's.
    private func watchClicks() {
        stopWatchingClicks()
        let mask: NSEvent.EventTypeMask = [.leftMouseDown, .rightMouseDown, .otherMouseDown]
        outsideClicks = NSEvent.addGlobalMonitorForEvents(matching: mask) { [weak self] _ in
            MainActor.assumeIsolated { self?.close() }
        }
        ownClicks = NSEvent.addLocalMonitorForEvents(matching: mask) { [weak self] event in
            MainActor.assumeIsolated {
                guard let self, let window = self.window else { return }
                if event.window !== window, event.window !== self.anchorWindow { self.close() }
            }
            return event
        }
    }

    private func stopWatchingClicks() {
        if let outsideClicks { NSEvent.removeMonitor(outsideClicks) }
        if let ownClicks { NSEvent.removeMonitor(ownClicks) }
        outsideClicks = nil
        ownClicks = nil
    }

    func windowDidChangeScreen(_: Notification) { close() }
}

/// A panel that floats, and takes the keyboard only when a control needs it, without making TidyPaws Helper the app in
/// front.
private final class FloatingPanel: NSPanel {
    var onEscape: () -> Void = {}

    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }

    /// Esc closes it, as it does a menu.
    override func cancelOperation(_: Any?) {
        onEscape()
    }
}

/// The panel's view in its window: it says when its size changes, so the window can follow.
final class PanelHostingController: NSHostingController<MonitorPanelView> {
    var onSize: ((NSSize) -> Void)?

    /// The panel for `monitor`, as tall as what it shows, and drawn from the window's very top: the window's title bar
    /// is hidden, so there's no room to keep for it.
    static func make(_ monitor: MonitorModel) -> PanelHostingController {
        let host = PanelHostingController(rootView: MonitorPanelView(monitor: monitor))
        host.sizingOptions = [.preferredContentSize]
        host.safeAreaRegions = []
        return host
    }

    override var preferredContentSize: NSSize {
        didSet {
            if preferredContentSize != oldValue { onSize?(preferredContentSize) }
        }
    }
}
