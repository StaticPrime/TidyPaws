import AppKit
import SwiftUI

/// What TidyPaws does as it opens, before its window shows. As GuardDog does, it shows its splash screen while it asks
/// GitHub whether there's a newer version, giving up after five seconds. With Automatic Updates on (the default), a
/// newer version is downloaded and installed straight away, its progress in the splash screen's place, and the new version
/// opens in place of this one. With it off, the window opens at once and the banner at the top says there's a newer
/// version. The window waits until then (`AppModel.hasOpened`), and so do links that came meanwhile.
@MainActor
final class Opening {
    /// How long the splash screen stays up, at least, so it never just flickers.
    private static let minimumSplash: Duration = .milliseconds(800)

    private let model: AppModel
    private var splash: SplashWindowController?
    private let startedAt = ContinuousClock.now
    private var isFinishing = false

    init(model: AppModel) {
        self.model = model
    }

    func start() {
        let showsSplash = Self.showsSplash
        if showsSplash {
            let splash = SplashWindowController(updater: model.updater)
            self.splash = splash
            splash.present()
        }
        model.updater.checkAsOpening(waiting: showsSplash) { [weak self] in self?.finish() }
    }

    /// Takes the splash screen away, once it's been up long enough, and lets the window open.
    private func finish() {
        guard !isFinishing else { return }
        isFinishing = true
        Task {
            let remaining = Self.minimumSplash - (ContinuousClock.now - startedAt)
            if splash != nil, remaining > .zero { try? await Task.sleep(for: remaining) }
            guard let splash else { return model.finishOpening() }
            self.splash = nil
            splash.fadeOut { [model] in model.finishOpening() }
        }
    }

    /// `-ShowsSplash NO` opens the window straight away, still checking for a newer version for the banner.
    private static var showsSplash: Bool {
        let arguments = UserDefaults.standard
        return arguments.object(forKey: "ShowsSplash") == nil || arguments.bool(forKey: "ShowsSplash")
    }
}

/// Keeps TidyPaws' window out of sight until TidyPaws has finished opening (`Opening`), then brings it forward once.
struct HiddenUntilOpened: NSViewRepresentable {
    let isOpen: Bool

    func makeNSView(context _: Context) -> WindowHider { WindowHider() }

    func updateNSView(_ view: WindowHider, context _: Context) {
        view.isOpen = isOpen
        view.apply()
    }
}

final class WindowHider: NSView {
    var isOpen = true
    private var holdsBack = false

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        apply()
    }

    func apply() {
        guard let window else { return }
        if !isOpen {
            guard !holdsBack else { return }
            holdsBack = true
            // See-through and untouchable at once, so it never flashes up; out of the way altogether once macOS has put it
            // on screen.
            window.alphaValue = 0
            window.ignoresMouseEvents = true
            DispatchQueue.main.async { [weak self, weak window] in
                guard let self, !self.isOpen else { return }
                window?.orderOut(nil)
            }
        } else if holdsBack {
            holdsBack = false
            window.alphaValue = 1
            window.ignoresMouseEvents = false
            window.makeKeyAndOrderFront(nil)
            NSApp.activate()
        }
    }
}
