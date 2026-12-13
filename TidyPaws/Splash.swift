import AppKit
import SwiftUI
import TidyPawsKit

/// The splash screen: a borderless window with TidyPaws' pug and name, in the middle of the screen while TidyPaws opens
/// and asks GitHub whether there's a newer version (see `Opening`). When TidyPaws updates itself as it opens, the same
/// window shows the download's and then the installation's progress. It's always dark, on the backdrop the window opens
/// on.
@MainActor
final class SplashWindowController: NSWindowController {
    static let size = NSSize(width: 380, height: 380)
    static let cornerRadius: CGFloat = 18
    private var observers: [NSObjectProtocol] = []

    init(updater: AppUpdater) {
        let window = SplashWindow(contentRect: NSRect(origin: .zero, size: Self.size), styleMask: [.borderless], backing: .buffered,
                                  defer: false)
        window.isOpaque = false
        window.backgroundColor = .clear
        window.hasShadow = true
        window.isMovableByWindowBackground = true
        window.isReleasedWhenClosed = false
        window.isRestorable = false
        window.isExcludedFromWindowsMenu = true
        window.collectionBehavior = [.moveToActiveSpace, .fullScreenAuxiliary]
        window.level = .floating
        let host = NSHostingView(rootView: SplashView(updater: updater))
        host.wantsLayer = true
        host.layer?.cornerRadius = Self.cornerRadius
        host.layer?.cornerCurve = .continuous
        host.layer?.masksToBounds = true
        window.contentView = host
        super.init(window: window)
        // Above TidyPaws' other windows while it's in front, but not over other apps' when it isn't.
        let center = NotificationCenter.default
        observers.append(center.addObserver(forName: NSApplication.didResignActiveNotification, object: nil, queue: .main) { [weak window] _ in
            MainActor.assumeIsolated { window?.level = .normal }
        })
        observers.append(center.addObserver(forName: NSApplication.didBecomeActiveNotification, object: nil, queue: .main) { [weak window] _ in
            MainActor.assumeIsolated { window?.level = .floating }
        })
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    func present() {
        guard let window else { return }
        if !window.isVisible { window.center() }
        window.alphaValue = 1
        window.orderFrontRegardless()
        window.makeKey()
        DispatchQueue.main.async { window.invalidateShadow() }
    }

    func fadeOut(then completion: @escaping @MainActor () -> Void) {
        observers.forEach(NotificationCenter.default.removeObserver)
        observers = []
        guard let window, window.isVisible else {
            completion()
            return
        }
        NSAnimationContext.runAnimationGroup({ context in
            context.duration = 0.18
            window.animator().alphaValue = 0
        }, completionHandler: {
            MainActor.assumeIsolated {
                window.orderOut(nil)
                completion()
            }
        })
    }
}

/// A borderless window that can still take clicks on its Cancel button.
private final class SplashWindow: NSWindow {
    override var canBecomeKey: Bool { true }
}

/// What the splash screen shows: the pug, TidyPaws' name and version, and, while TidyPaws updates itself as it opens, the
/// update's progress.
struct SplashView: View {
    let updater: AppUpdater

    private var isUpdating: Bool { updater.isOpeningUpdate || updater.stage == .restarting }

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: SplashWindowController.cornerRadius, style: .continuous)
        VStack(spacing: 0) {
            PugDisc(size: isUpdating ? 140 : 200, busy: isUpdating)
            if isUpdating {
                progress
                    .padding(.top, 14)
            } else {
                Text("TidyPaws")
                    .font(.system(size: 34, weight: .bold, design: .rounded))
                    .foregroundStyle(Theme.onBackdrop)
                    .padding(.top, 10)
                Text(AppModel.version)
                    .font(.callout)
                    .foregroundStyle(Theme.onBackdropSecondary)
                    .padding(.top, 2)
            }
        }
        .padding(.horizontal, 36)
        .frame(width: SplashWindowController.size.width, height: SplashWindowController.size.height)
        .background { SceneBackdrop(page: AppModel.Page.allCases[0]) }
        // A fine edge, so the window stands out from a dark desktop as well as a light one.
        .overlay(shape.strokeBorder(.white.opacity(0.16)))
        .clipShape(shape)
        .environment(\.colorScheme, .dark)
        .tint(Theme.tint)
        .animation(.easeInOut(duration: 0.25), value: isUpdating)
    }

    /// The download's or the installation's progress: a bar in TidyPaws' glow, and white words.
    private var progress: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("TidyPaws is Updating")
                .font(.system(size: 22, weight: .bold, design: .rounded))
                .foregroundStyle(Theme.onBackdrop)
                .frame(maxWidth: .infinity)
                .padding(.bottom, 14)
            ProgressView(value: fraction)
                .progressViewStyle(SplashBarStyle())
                .accessibilityLabel(caption)
            HStack(alignment: .firstTextBaseline) {
                Text(caption)
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(Theme.onBackdrop)
                    .monospacedDigit()
                Spacer(minLength: 8)
                if case .downloading = updater.stage {
                    Button("Cancel") { updater.cancel() }
                        .buttonStyle(PillButtonStyle())
                        .keyboardShortcut(.cancelAction)
                }
            }
            .frame(height: 30)
            .padding(.top, 6)
            Text(detail)
                .font(.system(size: 11))
                .foregroundStyle(Theme.onBackdropSecondary)
                .lineLimit(2, reservesSpace: true)
                .padding(.top, 2)
        }
    }

    /// The bar: the download, then the installation.
    private var fraction: Double {
        switch updater.stage {
        case let .downloading(_, received, size): size > 0 ? min(1, Double(received) / Double(size)) : 0
        case let .installing(_, fraction, _, started): started ? fraction : 0
        case .restarting: 1
        default: 0
        }
    }

    private var caption: String {
        switch updater.stage {
        case let .downloading(_, received, size):
            size > 0 ? "Downloading… \(Self.bytes(received)) of \(Self.bytes(size))" : "Downloading…"
        case .installing: "Updating…"
        case .restarting: "Opening the new version…"
        default: ""
        }
    }

    private var detail: String {
        switch updater.stage {
        case let .downloading(version, _, _): "Version \(version)"
        case let .installing(version, _, phase, started):
            started ? phase : "macOS asks for an administrator’s password to install version \(version)."
        default: ""
        }
    }

    private static func bytes(_ count: Int64) -> String {
        ByteCountFormatter.string(fromByteCount: count, countStyle: .file)
    }
}

/// The update's bar: TidyPaws' glow on a frosted track, whether or not the window is the one in use.
private struct SplashBarStyle: ProgressViewStyle {
    func makeBody(configuration: Configuration) -> some View {
        GeometryReader { proxy in
            ZStack(alignment: .leading) {
                Capsule().fill(.white.opacity(0.16))
                Capsule().fill(Theme.glow)
                    .frame(width: proxy.size.width * min(max(configuration.fractionCompleted ?? 0, 0), 1))
            }
        }
        .frame(height: 6)
    }
}
