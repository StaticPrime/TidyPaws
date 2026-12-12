import Foundation

/// macOS's record that an installer package put something on the Mac: a property list and a list of what it
/// installed, in /var/db/receipts. Uninstalling an app that came in a package can forget its receipt, once what the
/// package put there is gone, so the installer runs afresh next time. Apple's own receipts are never offered.
public struct PackageReceipt: Codable, Sendable, Equatable, Hashable {
    /// The package's ID, as `us.zoom.pkg.videomeeting`.
    public var id: String
    public var version: String?
    /// Where the package put what it installed, as a full path on the startup disk: `/Applications`.
    public var location: String

    public init(id: String, version: String? = nil, location: String) {
        self.id = id
        self.version = version
        self.location = location
    }
}

public enum PackageReceipts {
    /// Where macOS keeps receipts.
    public static let folder = "/private/var/db/receipts"

    /// The receipt's own files, which forgetting it removes.
    public static func paths(of id: String, folder: String = folder) -> [String] {
        [folder + "/" + id + ".plist", folder + "/" + id + ".bom"]
    }

    /// Whether `id` is a package ID TidyPaws may offer to forget: plain letters, digits, dots, hyphens and underscores,
    /// and never one of Apple's.
    public static func isForgettable(_ id: String) -> Bool {
        guard !id.isEmpty, id.count <= 255, let first = id.unicodeScalars.first,
              CharacterSet.alphanumerics.contains(first) else { return false }
        let allowed = CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789._-")
        guard id.unicodeScalars.allSatisfy(allowed.contains) else { return false }
        return !id.lowercased().hasPrefix("com.apple.")
    }

    /// The receipt with this ID, read from its property list; nil when there's none, or it isn't for the startup disk.
    /// The receipt keeps `PackageIdentifier`, `InstallPrefixPath` and `PackageVersion`; what `pkgutil --pkg-info-plist`
    /// prints names them `pkgid`, `install-location` and `pkg-version`, with a `volume`, and either is read.
    public static func receipt(_ id: String, folder: String = folder) -> PackageReceipt? {
        guard isForgettable(id),
              let data = FileManager.default.contents(atPath: folder + "/" + id + ".plist"),
              let plist = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any],
              (plist["PackageIdentifier"] ?? plist["pkgid"]) as? String == id,
              (plist["volume"] as? String ?? "/") == "/" else { return nil }
        let location = ((plist["InstallPrefixPath"] ?? plist["install-location"]) as? String ?? "")
            .trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        return PackageReceipt(id: id, version: (plist["PackageVersion"] ?? plist["pkg-version"]) as? String,
                              location: location.isEmpty ? "/" : "/" + location)
    }

    /// Every receipt there is but Apple's.
    public static func all(folder: String = folder) -> [PackageReceipt] {
        let names = (try? FileManager.default.contentsOfDirectory(atPath: folder)) ?? []
        return names.filter { $0.hasSuffix(".plist") }.map { String($0.dropLast(".plist".count)) }.sorted()
            .compactMap { receipt($0, folder: folder) }
    }

    /// The names at the top of what a package installed, from what `pkgutil --files` printed: `zoom.us.app` for a
    /// package installed in /Applications. The resource forks macOS writes as `._` files are left out.
    public static func topLevel(_ listing: String) -> Set<String> {
        Set(listing.split(whereSeparator: \.isNewline).compactMap { line in
            let first = line.split(separator: "/", maxSplits: 1).first.map(String.init) ?? ""
            return first.isEmpty || first == "." || first.hasPrefix("._") ? nil : first
        })
    }

    /// Why a receipt has to stay, if it does: something the package installed is still there. `root` is where the
    /// startup disk is, "" on a Mac.
    public static func reasonToKeep(_ receipt: PackageReceipt, listing: String?, root: String = "") -> String? {
        guard let listing else { return "macOS didn’t say what that package installed, so its receipt stays." }
        let still = topLevel(listing).sorted().filter { name in
            FileManager.default.fileExists(atPath: root + (receipt.location == "/" ? "" : receipt.location) + "/" + name)
        }
        guard let first = still.first else { return nil }
        return "\(first) is still on the Mac, so the receipt for what installed it stays."
    }

    /// What `pkgutil --files` prints for a package, run as whoever asks.
    public static func listing(_ id: String, runner: CommandRunner) -> String? {
        guard isForgettable(id) else { return nil }
        let outcome = runner.run(ToolCommand(program: "/usr/sbin/pkgutil", arguments: ["--files", id], timeout: 60))
        return outcome.succeeded ? outcome.output : nil
    }

    /// When the receipts last changed, to know when an index of them is out of date.
    public static func changed(folder: String = folder) -> Date? {
        (try? FileManager.default.attributesOfItem(atPath: folder))?[.modificationDate] as? Date
    }

    /// Forgets the package's receipt, as an administrator.
    static func forgetCommand(_ id: String) -> ToolCommand {
        ToolCommand(program: "/usr/sbin/pkgutil", arguments: ["--forget", id], timeout: 60)
    }
}

/// Which apps packages installed, from every receipt but Apple's: an app is a package's when the package put it in
/// the app's folder, at the top of what it installed. Made once for a look at every app.
public struct ReceiptIndex: Sendable {
    private var apps: [String: [PackageReceipt]] = [:]

    public init() {}

    /// `listing` gives what `pkgutil --files` prints for a package, or nil if it can't.
    public init(folder: String = PackageReceipts.folder, listing: (String) -> String?) {
        for receipt in PackageReceipts.all(folder: folder) {
            guard let files = listing(receipt.id) else { continue }
            for name in PackageReceipts.topLevel(files) where name.hasSuffix(".app") {
                apps[(receipt.location == "/" ? "" : receipt.location) + "/" + name, default: []].append(receipt)
            }
        }
    }

    /// The receipts of the packages that installed the app at `appPath`.
    public func receipts(for appPath: String) -> [PackageReceipt] { apps[appPath] ?? [] }
}
