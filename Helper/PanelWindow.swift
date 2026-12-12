import AppKit
import SwiftUI

/// The broom's panel in a floating window of its own, as GuardDog's is: it hangs just under the broom, over other
/// windows on every Space, and takes clicks without bringing TidyPaws Helper forward. A click anywhere else, Esc, or the
/// broom again closes it. It grows and shrinks with what it shows, its top staying under the menu bar.
///
/// A tile's details open in a second window beside it, on the side with room, its top level with the panel's. It
/// closes with the panel, and Esc while it has the keyboard closes only it.
@MainActor
final class PanelWindow: NSObject, NSWindowDelegate {
    private(set) var window: NSPanel?
    private(set) var side: NSPanel?
    private let content: () -> NSViewController
    private let sideContent: (() -> NSViewController)?
    private var outsideClicks: Any?
    private var ownClicks: Any?
    /// The window of the button it hangs from: clicks there are the button's to answer.
    private weak var anchorWindow: NSWindow?
    var onOpen: () -> Void = {}
    var onClose: () -> Void = {}
    /// Esc in the details: they're the menu bar's to hide.
    var onSideEscape: () -> Void = {}

    /// How far the panel is from the menu bar, and from the screen's edge; and the details from the panel.
    static let gap: CGFloat = 5
    static let margin: CGFloat = 8
    static let sideGap: CGFloat = 10
    static let identifier = NSUserInterfaceItemIdentifier("TidyPawsPanel")

    init(content: @escaping () -> NSViewController, side: (() -> NSViewController)? = nil) {
        self.content = content
        sideContent = side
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
        side?.orderOut(nil)
        window.orderOut(nil)
        stopWatchingClicks()
        onClose()
    }

    /// Shows the details beside the panel, while it's open.
    func showSide() {
        guard let window, window.isVisible, let sideContent else { return }
        let panel = side ?? makeWindow(sideContent()) { [weak self] in self?.onSideEscape() }
        side = panel
        placeSide(panel)
        panel.orderFrontRegardless()
    }

    func closeSide() {
        side?.orderOut(nil)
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

    /// Beside the panel, on the left when there's room there, its top level with the panel's.
    private func placeSide(_ panel: NSPanel) {
        guard let window else { return }
        let main = window.frame
        let size = panel.frame.size
        let visible = (window.screen ?? NSScreen.main)?.visibleFrame ?? main
        var x = main.minX - Self.sideGap - size.width
        if x < visible.minX + Self.margin { x = main.maxX + Self.sideGap }
        var top = main.maxY
        // Kept on the screen when it's taller than the room under the panel's top.
        if top - size.height < visible.minY + Self.margin { top = min(visible.maxY, visible.minY + Self.margin + size.height) }
        panel.setFrameTopLeftPoint(NSPoint(x: x, y: top))
    }

    private func makeWindow() -> NSPanel {
        makeWindow(content()) { [weak self] in self?.close() }
    }

    private func makeWindow(_ controller: NSViewController, escape: @escaping () -> Void) -> NSPanel {
        let size = controller.view.fittingSize
        let panel = FloatingPanel(contentRect: NSRect(origin: .zero, size: size),
                                  styleMask: [.titled, .closable, .fullSizeContentView, .nonactivatingPanel,
                                              .utilityWindow],
                                  backing: .buffered, defer: false)
        panel.identifier = Self.identifier
        panel.title = "TidyPaws"
        panel.titleVisibility = .hidden
        panel.wearGlass()
        // The panel is drawn dark whatever the Mac's look, as the window's sections are.
        panel.appearance = NSAppearance(named: .darkAqua)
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
        panel.onEscape = escape
        panel.delegate = self
        panel.contentViewController = controller
        if size.width > 0, size.height > 0 { panel.setContentSize(size) }
        if let host = controller as? SizeReporting {
            host.onSize = { [weak self, weak panel] size in
                guard let panel, size.width > 0, size.height > 0 else { return }
                let content = panel.contentRect(forFrameRect: panel.frame)
                let next = NSRect(x: content.minX, y: content.maxY - size.height, width: size.width, height: size.height)
                panel.setFrame(panel.frameRect(forContentRect: next), display: true)
                if let self, panel === self.side { self.placeSide(panel) }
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
                if event.window !== window, event.window !== self.side, event.window !== self.anchorWindow { self.close() }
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

/// A view in a window that says when its size changes, so the window can follow.
@MainActor
protocol SizeReporting: AnyObject {
    var onSize: ((NSSize) -> Void)? { get set }
}

/// The panel's view, or the details', in its window.
final class PanelHostingController<Root: View>: NSHostingController<Root>, SizeReporting {
    var onSize: ((NSSize) -> Void)?

    /// `root`, as tall as what it shows, and drawn from the window's very top: the window's title bar is hidden, so
    /// there's no room to keep for it.
    static func make(_ root: Root) -> PanelHostingController<Root> {
        let host = PanelHostingController(rootView: root)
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
