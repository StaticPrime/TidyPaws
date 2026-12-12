import AppKit

/// A question or a word in front of every app, that doesn't stop the Helper's work while it waits.
@MainActor
final class FloatingAlert: NSObject {
    private var alert: NSAlert?
    private var actions: [() -> Void] = []

    var isShowing: Bool { alert != nil }

    func show(_ message: String, _ detail: String, buttons: [(title: String, action: () -> Void)]) {
        close()
        let new = NSAlert()
        new.messageText = message
        new.informativeText = detail
        new.icon = NSWorkspace.shared.icon(forFile: HelperDelegate.app.path)
        actions = buttons.map(\.action)
        for (index, button) in buttons.enumerated() {
            let added = new.addButton(withTitle: button.title)
            added.tag = index
            added.target = self
            added.action = #selector(chose(_:))
        }
        new.layout()
        let window = new.window
        // The Helper has no Dock icon to bring it back by: it stays in front, on every Space.
        window.level = .floating
        window.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        window.hidesOnDeactivate = false
        window.isReleasedWhenClosed = false
        window.center()
        alert = new
        NSApp.activate()
        window.makeKeyAndOrderFront(nil)
        window.orderFrontRegardless()
    }

    func close() {
        alert?.window.orderOut(nil)
        alert = nil
        actions = []
    }

    @objc private func chose(_ button: NSButton) {
        let action = actions.indices.contains(button.tag) ? actions[button.tag] : nil
        close()
        action?()
    }
}
