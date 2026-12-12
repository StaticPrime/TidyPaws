import AppKit
import SwiftUI

/// Screen Cleaning: every screen goes black and TidyPaws keeps every key press, click and swipe to itself, so the
/// screen, keyboard and trackpad can be wiped. Holding Esc for 3 seconds finishes, and it ends by itself after
/// 2 minutes. No Accessibility permission is needed: TidyPaws is in front and takes the events meant for it, and macOS
/// is asked to hide the Dock and menu bar and not switch apps. The power button, brightness and volume keys still work,
/// as macOS handles them, and Force Quit (⌥⌘Esc) is left alone as a way out should anything go wrong.
@MainActor
final class ScreenCleaning {
    static let shared = ScreenCleaning()
    /// How long it lasts at most.
    static let length: Duration = .seconds(120)
    /// How long Esc is held to finish.
    static let hold: Duration = .seconds(3)
    /// The Esc key's code.
    private static let escape: UInt16 = 53

    let state = ScreenCleaningState()
    private var windows: [NSWindow] = []
    private var monitor: Any?
    private var savedOptions: NSApplication.PresentationOptions = []
    private var ending: Task<Void, Never>?
    private var holding: Task<Void, Never>?

    var isRunning: Bool { !windows.isEmpty }

    func start() {
        guard !isRunning else { return }
        let now = Date()
        state.endsAt = now.addingTimeInterval(TimeInterval(Self.length.components.seconds))
        state.heldSince = nil
        // Every event TidyPaws is given is kept from everything else, but Esc is watched for finishing.
        monitor = NSEvent.addLocalMonitorForEvents(matching: Self.swallowed) { [weak self] event in
            self?.watch(event)
            return nil
        }
        for screen in NSScreen.screens {
            let window = CleaningWindow(contentRect: screen.frame, styleMask: .borderless, backing: .buffered,
                                        defer: false, screen: screen)
            window.setFrame(screen.frame, display: false)
            window.level = .screenSaver
            window.backgroundColor = .black
            window.isOpaque = true
            window.hasShadow = false
            window.isReleasedWhenClosed = false
            window.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
            window.contentView = NSHostingView(rootView: ScreenCleaningView(state: state))
            windows.append(window)
        }
        NSApp.activate()
        for window in windows { window.orderFrontRegardless() }
        (windows.first { $0.screen == NSScreen.main } ?? windows.first)?.makeKey()
        savedOptions = NSApp.presentationOptions
        var options: NSApplication.PresentationOptions = [.hideDock, .hideMenuBar, .disableProcessSwitching,
                                                          .disableHideApplication, .disableAppleMenu,
                                                          .disableSessionTermination]
        if #available(macOS 27, *) { options.insert(.disableScreenCornerInteractions) }
        NSApp.presentationOptions = options
        NSCursor.hide()
        ending = Task { [weak self] in
            try? await Task.sleep(for: Self.length)
            guard !Task.isCancelled else { return }
            self?.finish()
        }
    }

    func finish() {
        guard isRunning else { return }
        ending?.cancel()
        ending = nil
        holding?.cancel()
        holding = nil
        state.heldSince = nil
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
        NSApp.presentationOptions = savedOptions
        for window in windows { window.orderOut(nil) }
        windows = []
        NSCursor.unhide()
    }

    /// Esc pressed starts the hold, and let go before 3 seconds starts it over.
    private func watch(_ event: NSEvent) {
        guard event.type == .keyDown || event.type == .keyUp, event.keyCode == Self.escape else { return }
        if event.type == .keyUp {
            holding?.cancel()
            holding = nil
            state.heldSince = nil
        } else if holding == nil {
            state.heldSince = Date()
            holding = Task { [weak self] in
                try? await Task.sleep(for: Self.hold)
                guard !Task.isCancelled else { return }
                self?.finish()
            }
        }
    }

    private static let swallowed: NSEvent.EventTypeMask = [
        .keyDown, .keyUp, .flagsChanged,
        .leftMouseDown, .leftMouseUp, .leftMouseDragged, .rightMouseDown, .rightMouseUp, .rightMouseDragged,
        .otherMouseDown, .otherMouseUp, .otherMouseDragged, .mouseMoved, .scrollWheel,
        .magnify, .swipe, .rotate, .beginGesture, .endGesture, .smartMagnify, .pressure, .directTouch,
        .tabletPoint, .tabletProximity,
    ]
}

/// What the black screens show: when it ends, and how long Esc has been held.
@Observable
@MainActor
final class ScreenCleaningState {
    var endsAt = Date()
    var heldSince: Date?
}

/// A borderless window that can be the one keys go to.
private final class CleaningWindow: NSWindow {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { true }
}

/// The black screen: a few dim words in the middle, so smudges show, and a ring that fills while Esc is held.
struct ScreenCleaningView: View {
    let state: ScreenCleaningState
    /// For `-TPSnapshots`: the moment to draw, rather than now.
    var at: Date?

    var body: some View {
        TimelineView(.periodic(from: .now, by: 0.1)) { context in
            let now = at ?? context.date
            let left = max(0, Int(state.endsAt.timeIntervalSince(now).rounded(.up)))
            VStack(spacing: 14) {
                ZStack {
                    Circle().stroke(.white.opacity(0.14), lineWidth: 4)
                    if let held = state.heldSince {
                        let done = min(1, now.timeIntervalSince(held) / Double(ScreenCleaning.hold.components.seconds))
                        Circle()
                            .trim(from: 0, to: done)
                            .stroke(.white.opacity(0.6), style: StrokeStyle(lineWidth: 4, lineCap: .round))
                            .rotationEffect(.degrees(-90))
                    }
                    Image(systemName: "sparkles").font(.system(size: 22, weight: .medium))
                }
                .frame(width: 58, height: 58)
                Text("Screen Cleaning").font(.title2.weight(.semibold))
                Text("Wipe your screen, keyboard and trackpad. They do nothing until you’re done.")
                    .font(.body)
                Text(state.heldSince == nil
                     ? "Hold Esc for 3 seconds to finish. Ends by itself in \(left / 60):\(String(format: "%02d", left % 60))."
                     : "Keep holding Esc…")
                    .font(.callout)
                    .monospacedDigit()
            }
            .multilineTextAlignment(.center)
            .foregroundStyle(.white.opacity(0.5))
            .padding(40)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(.black)
        }
        .environment(\.colorScheme, .dark)
    }
}

/// Asked before the screens go black, saying what will happen and how to finish.
struct ScreenCleaningSheet: View {
    let model: AppModel
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(spacing: 14) {
                IconTile(symbol: "sparkles", palette: .violet, size: 44)
                Text("Clean Your Screen").font(.title2.weight(.semibold))
            }
            VStack(alignment: .leading, spacing: 10) {
                Label("Every screen goes black for up to 2 minutes, so smudges and dust show up.",
                      systemImage: "display")
                Label("The keyboard, trackpad and mouse do nothing meanwhile, so you can wipe them too.",
                      systemImage: "keyboard")
                Label("Hold Esc for 3 seconds to finish sooner.", systemImage: "escape")
                Label("The power button, brightness and volume keys still work.", systemImage: "sun.max")
            }
            .labelStyle(SheetLineStyle())
            .fixedSize(horizontal: false, vertical: true)
            HStack {
                Spacer()
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Start") {
                    dismiss()
                    // Once the sheet has gone, so it isn't drawn over the black.
                    Task {
                        try? await Task.sleep(for: .milliseconds(400))
                        model.startScreenCleaning()
                    }
                }
                .glassButton(prominent: true)
                .keyboardShortcut(.defaultAction)
            }
        }
        .padding(24)
        .frame(width: 460)
    }
}
