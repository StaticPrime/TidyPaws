import AppKit
import SwiftUI

/// About TidyPaws, in a window of its own: the logo, the version, the copyright line from Info.plist and what
/// TidyPaws is built on. The app and TidyPaws Helper each show it themselves.
final class AboutWindowController: NSWindowController {
    private static var shared: AboutWindowController?

    /// Shows the About window, creating it the first time.
    static func show() {
        let controller = shared ?? AboutWindowController()
        shared = controller
        if controller.window?.isVisible != true { controller.window?.center() }
        NSApp.activate()
        controller.showWindow(nil)
        controller.window?.makeKeyAndOrderFront(nil)
    }

    private init() {
        let window = AboutWindow(contentRect: .zero, styleMask: [.titled, .closable], backing: .buffered, defer: true)
        window.title = "About TidyPaws"
        window.titleVisibility = .hidden
        window.titlebarAppearsTransparent = true
        window.isMovableByWindowBackground = true
        window.isExcludedFromWindowsMenu = true
        window.isRestorable = false
        window.isReleasedWhenClosed = false
        // It stays light in Dark Mode, so the logo looks the way it was drawn.
        window.appearance = NSAppearance(named: .aqua)
        let host = NSHostingController(rootView: AboutView())
        window.contentViewController = host
        window.setContentSize(host.view.fittingSize)
        super.init(window: window)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }
}

/// Esc closes the window, as it does the standard About panel.
private final class AboutWindow: NSWindow {
    override func cancelOperation(_ sender: Any?) { performClose(sender) }
}

struct AboutView: View {
    /// "Version 0.1.0 (1)", as the standard About panel writes it.
    static var version: String {
        let marketing = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? ""
        let build = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? ""
        return build.isEmpty || build == marketing ? "Version \(marketing)" : "Version \(marketing) (\(build))"
    }

    /// The copyright line, one sentence per line.
    static var copyright: String {
        (Bundle.main.object(forInfoDictionaryKey: "NSHumanReadableCopyright") as? String ?? "")
            .replacingOccurrences(of: ". ", with: ".\n")
    }

    /// The licenses TidyPaws carries, in the app's Resources, which TidyPaws Helper finds from inside the app; nil when
    /// they aren't there.
    static var licenses: URL? {
        let main = Bundle.main.bundleURL
        let places = [Bundle.main.resourceURL?.appending(path: "Licenses"),
                      main.deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
                          .appending(path: "Resources/Licenses")]
        return places.compactMap { $0 }.first { FileManager.default.fileExists(atPath: $0.appending(path: "LICENSING.md").path) }
    }

    var body: some View {
        VStack(spacing: 0) {
            Image("AboutLogo")
                .resizable()
                .interpolation(.high)
                .frame(width: 240, height: 240)
                .accessibilityLabel("TidyPaws")
            Text(Self.version)
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
                .textSelection(.enabled)
                .padding(.top, 10)
            Text(Self.copyright)
                .font(.system(size: 10))
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .lineSpacing(2)
                .padding(.top, 8)
            Credits()
                .padding(.top, 10)
        }
        .padding(EdgeInsets(top: 0, leading: 30, bottom: 24, trailing: 30))
        .fixedSize()
    }
}

/// What TidyPaws is built on.
private struct Credits: View {
    var body: some View {
        VStack(spacing: 2) {
            Text("TidyPaws’ cleaning rules are open for anyone to read.")
            Text("It never sends anything about your Mac anywhere.")
            Text("It includes work from Homebrew, BleachBit and d3-hierarchy.")
                .padding(.top, 6)
            if let licenses = AboutView.licenses {
                Button("Show Licenses") {
                    NSWorkspace.shared.activateFileViewerSelecting([licenses.appending(path: "LICENSING.md")])
                }
                .buttonStyle(.link)
                .foregroundStyle(.tint)
            }
        }
        .font(.system(size: 10))
        .foregroundStyle(.secondary)
        .multilineTextAlignment(.center)
    }
}
