import Foundation
// Kept inside: the plan is plain values, so its users needn't import the update library.
internal import PuggleUpdate

/// What a downloaded update is, which decides how it's opened.
public enum ArchiveKind: String, Codable, Sendable, CaseIterable {
    case dmg, zip, tar, pkg, app

    /// The kind a file's name says it is; nil when it doesn't say, as with VS Code's download, whose address ends in
    /// "stable".
    public init?(fileName: String) {
        let name = fileName.lowercased()
        let tarEndings = [".tar", ".tar.gz", ".tgz", ".tar.bz2", ".tbz", ".tbz2", ".tar.xz", ".txz"]
        if name.hasSuffix(".dmg") {
            self = .dmg
        } else if name.hasSuffix(".zip") {
            self = .zip
        } else if tarEndings.contains(where: name.hasSuffix) {
            self = .tar
        } else if name.hasSuffix(".pkg") || name.hasSuffix(".mpkg") {
            self = .pkg
        } else if name.hasSuffix(".app") {
            self = .app
        } else {
            return nil
        }
    }

    /// The kind the file at `path` is, from its first and last bytes, for a download whose name doesn't say. A disk
    /// image ends with a "koly" block; a zip starts "PK"; an installer package is a xar archive; a tar is recognised by
    /// its header, or by the gzip, bzip2 or xz it's usually packed in.
    public static func sniff(_ path: String) -> ArchiveKind? {
        var isFolder: ObjCBool = false
        guard FileManager.default.fileExists(atPath: path, isDirectory: &isFolder) else { return nil }
        if isFolder.boolValue {
            return FileManager.default.fileExists(atPath: path + "/Contents/Info.plist") ? .app : nil
        }
        guard let handle = FileHandle(forReadingAtPath: path) else { return nil }
        defer { try? handle.close() }
        guard let head = try? handle.read(upToCount: 512), !head.isEmpty else { return nil }
        let bytes = [UInt8](head)
        func starts(_ magic: [UInt8], at offset: Int = 0) -> Bool {
            bytes.count >= offset + magic.count && Array(bytes[offset ..< offset + magic.count]) == magic
        }
        if starts([0x50, 0x4B, 0x03, 0x04]) { return .zip }
        if starts(Array("xar!".utf8)) { return .pkg }
        if let size = try? handle.seekToEnd(), size >= 512 {
            try? handle.seek(toOffset: size - 512)
            if let tail = try? handle.read(upToCount: 4), tail == Data("koly".utf8) { return .dmg }
        }
        if starts(Array("ustar".utf8), at: 257) || starts([0x1F, 0x8B]) || starts(Array("BZh".utf8))
            || starts([0xFD, 0x37, 0x7A, 0x58, 0x5A, 0x00]) {
            return .tar
        }
        return nil
    }
}

/// One step of installing an update. Steps only describe; TidyPaws Helper carries them out, in order, stopping at the
/// first that fails and then running the plan's clean-up.
public enum InstallStep: Codable, Sendable, Equatable {
    /// Checks the download against its feed's signature or its cask's checksum (`DownloadVerifier`).
    case checkDownload(file: String, check: DownloadCheck)
    /// Mounts a disk image read-only at `mountPoint`, where Finder won't show it and nothing in it opens.
    case mount(ToolCommand, mountPoint: String)
    /// Unpacks an archive into `folder`.
    case unpack(ToolCommand, folder: String)
    /// Finds the app with `bundleID` in `folder` (`UpdateInstall.findApp`), preferring one called `name`. The steps
    /// after it act on the app it found.
    case findApp(folder: String, bundleID: String, name: String)
    /// Checks the app found against the one installed at `installed` (`CodeSignatureCheck`).
    case checkSigning(installed: String)
    /// Finds the one installer package at the top of `folder` (`UpdateInstall.findPackage`), for an update that comes as
    /// a package inside a disk image or archive, and copies it to `copyTo`, which is kept for Installer once the rest is
    /// tidied away.
    case findPackage(folder: String, copyTo: String)
    /// Asks the app to quit, and waits until it has.
    case quit(bundleID: String)
    /// Copies the app found to `path`, beside the installed copy on the same volume, keeping all of it as it is.
    case stage(path: String)
    /// Swaps the staged copy and the installed one in one step, so there's never a moment without the app
    /// (`UpdateInstall.swap`).
    case swap(staged: String, installed: String)
    /// Moves the old copy, which the swap left where the new one was staged, to the Trash, keeping its owner and
    /// permissions.
    case trash(path: String)
    /// Runs `pkgutil --check-signature` on an installer package, whose signer must be a Developer ID Installer of the
    /// installed app's team (`UpdateInstall.packageIsFromTeam`).
    case checkPackage(ToolCommand, sameTeamAs: String)
    /// Opens something with `open`: Installer with a package, the App Store's updates, or an app that updates itself.
    case open(ToolCommand)
    /// Runs a program that installs the update itself: `brew upgrade --cask`.
    case run(ToolCommand)
    /// Unmounts a disk image.
    case detach(ToolCommand)
    /// Removes a folder, or a download, TidyPaws made for this update.
    case removeFolder(path: String)

    /// What's happening, in plain words, for the person watching.
    public var title: String {
        switch self {
        case .checkDownload: "Checking the download"
        case .mount: "Opening the disk image"
        case .unpack: "Unpacking the download"
        case .findApp: "Finding the app"
        case .checkSigning: "Checking who signed the app"
        case .findPackage: "Finding the installer"
        case .quit: "Quitting the app"
        case .stage: "Putting the new copy beside the old one"
        case .swap: "Swapping in the new copy"
        case .trash: "Moving the old copy to the Trash"
        case .checkPackage: "Checking who signed the installer"
        case .open: "Opening"
        case .run: "Updating with Homebrew"
        case .detach: "Closing the disk image"
        case .removeFolder: "Tidying up"
        }
    }
}

/// How an update is installed: steps that stop at the first failure, and clean-up steps that run afterwards
/// whatever happened. It's worked out from what's known, without running or opening anything.
public struct InstallPlan: Codable, Sendable, Equatable {
    public var steps: [InstallStep]
    public var cleanup: [InstallStep]

    public init(steps: [InstallStep], cleanup: [InstallStep] = []) {
        self.steps = steps
        self.cleanup = cleanup
    }

    /// Why TidyPaws won't install an update, said so the person knows what to do instead.
    public enum Problem: Error, Equatable, CustomStringConvertible {
        /// There's no https download.
        case nothingToDownload
        /// Nothing about the download can be checked: a feed signed only with DSA, or not at all.
        case notCheckable
        /// A downloaded app folder can't be checked against a signature or checksum, which are of files.
        case folderNotCheckable
        /// Homebrew installed the app, but its `brew` wasn't given.
        case noHomebrew
        /// A path wasn't a full one.
        case notFullPath(String)

        public var description: String {
            switch self {
            case .nothingToDownload:
                "There’s nothing TidyPaws can download for this update, so update it from inside the app."
            case .notCheckable: "TidyPaws can’t check this update is genuine, so update it from inside the app."
            case .folderNotCheckable: "This download can’t be checked against what its developer published."
            case .noHomebrew: "Homebrew installed this app, but TidyPaws can’t find Homebrew to update it."
            case let .notFullPath(path): "“\(path)” isn’t a full path."
            }
        }
    }

    /// Whether TidyPaws downloads `candidate` itself, rather than leaving it to the App Store, the app or Homebrew.
    public static func needsDownload(_ candidate: UpdateCandidate) -> Bool {
        switch candidate.source {
        case .appStore, .updatesItself: false
        case .cask: !candidate.isHomebrewInstalled
        case .sparkle: true
        }
    }

    /// Why `candidate` can't be installed by TidyPaws; nil when it can. Asked before anything is downloaded, so the
    /// Updater can say "Update it from inside the app" at once.
    public static func problem(for candidate: UpdateCandidate) -> Problem? {
        guard needsDownload(candidate) else { return nil }
        guard let url = candidate.downloadURL, url.scheme?.lowercased() == "https" else { return .nothingToDownload }
        if candidate.check == .unverifiable { return .notCheckable }
        return nil
    }

    /// The plan for an update that needs nothing downloaded by TidyPaws: the App Store's, an app that updates itself,
    /// or a cask Homebrew installed, updated by the `brew` at that path with Homebrew's analytics off. Nil for one that
    /// does need a download.
    public static func withoutDownload(for candidate: UpdateCandidate, brew: String? = nil) throws -> InstallPlan? {
        switch candidate.source {
        case .appStore:
            return InstallPlan(steps: [.open(UpdateInstall.open([candidate.appStorePage.absoluteString]))])
        case .updatesItself:
            return InstallPlan(steps: [.open(UpdateInstall.open([candidate.appPath]))])
        case let .cask(token) where candidate.isHomebrewInstalled:
            guard let brew else { throw Problem.noHomebrew }
            guard brew.hasPrefix("/") else { throw Problem.notFullPath(brew) }
            return InstallPlan(steps: [.run(UpdateInstall.brewUpgrade(brew: brew, token: token))])
        case .cask, .sparkle:
            return nil
        }
    }

    /// The plan for a downloaded update, `archive` of `kind`. `workFolder` is TidyPaws' own folder for this update,
    /// where a disk image is mounted or an archive unpacked; `stagingFolder` is an empty folder on the same volume as
    /// the installed app (`UpdateInstall.stagingFolder`), where the new copy waits to be swapped in.
    ///
    /// The new copy is staged before the app is asked to quit, so it's closed only for the swap. A package is checked
    /// and handed to Installer, which shows what it installs; it's kept, as Installer still needs it. A package that
    /// comes inside a disk image or archive is copied out first, so the rest can be tidied away. An update that needs
    /// nothing downloaded has its plan from `withoutDownload` instead.
    public static func make(for candidate: UpdateCandidate, archive: String, kind: ArchiveKind, workFolder: String,
                            stagingFolder: String) throws -> InstallPlan {
        if let problem = problem(for: candidate) { throw problem }
        guard needsDownload(candidate) else { throw Problem.nothingToDownload }
        for path in [archive, workFolder, stagingFolder, candidate.appPath] where !path.hasPrefix("/") {
            throw Problem.notFullPath(path)
        }
        let check = InstallStep.checkDownload(file: archive, check: candidate.check)
        let installedName = (candidate.appPath as NSString).lastPathComponent
        if candidate.installsPackage, kind != .pkg {
            return try packageInside(candidate, archive: archive, kind: kind, check: check, workFolder: workFolder,
                                     name: (installedName as NSString).deletingPathExtension + ".pkg")
        }
        let staged = (stagingFolder as NSString).appendingPathComponent(installedName)
        var steps: [InstallStep] = []
        var cleanup: [InstallStep] = []
        let folder: String
        switch kind {
        case .pkg:
            let signer = InstallStep.checkPackage(UpdateInstall.checkPackage(archive), sameTeamAs: candidate.appPath)
            let installer = InstallStep.open(UpdateInstall.open(["-b", "com.apple.installer", archive]))
            return InstallPlan(steps: [check, signer, installer])
        case .dmg:
            folder = (workFolder as NSString).appendingPathComponent("mount")
            steps = [check, .mount(UpdateInstall.attach(archive, at: folder), mountPoint: folder)]
            cleanup = [.detach(UpdateInstall.detach(folder))]
        case .zip:
            folder = (workFolder as NSString).appendingPathComponent("unpacked")
            steps = [check, .unpack(UpdateInstall.unzip(archive, into: folder), folder: folder)]
        case .tar:
            folder = (workFolder as NSString).appendingPathComponent("unpacked")
            steps = [check, .unpack(UpdateInstall.untar(archive, into: folder), folder: folder)]
        case .app:
            // A folder has no checksum or signature of its own to check; only its code signature.
            guard candidate.check == .codeSignatureOnly else { throw Problem.folderNotCheckable }
            folder = (archive as NSString).deletingLastPathComponent
        }
        steps += [.findApp(folder: folder, bundleID: candidate.bundleID, name: installedName),
                  .checkSigning(installed: candidate.appPath),
                  .stage(path: staged),
                  .quit(bundleID: candidate.bundleID),
                  .swap(staged: staged, installed: candidate.appPath),
                  .trash(path: staged)]
        cleanup += [.removeFolder(path: stagingFolder), .removeFolder(path: workFolder)]
        return InstallPlan(steps: steps, cleanup: cleanup)
    }

    /// Whether an update ends with Installer, which finishes it: a package, on its own or inside what was downloaded.
    /// It needs no staging folder, and the app's version changes only once Installer is through.
    public static func opensInstaller(_ candidate: UpdateCandidate, kind: ArchiveKind) -> Bool {
        kind == .pkg || candidate.installsPackage
    }

    /// The plan for a package inside a disk image or archive, as Sparkle's `installationType` "package" sends it: the
    /// download is checked, opened, and its one package copied out as `name` beside it, where it's checked and handed
    /// to Installer as a package on its own is. What was unpacked, or mounted, and the download itself are tidied away.
    private static func packageInside(_ candidate: UpdateCandidate, archive: String, kind: ArchiveKind,
                                      check: InstallStep, workFolder: String, name: String) throws -> InstallPlan {
        let package = (workFolder as NSString).appendingPathComponent(name)
        let folder: String
        var steps = [check]
        var cleanup: [InstallStep] = []
        switch kind {
        case .dmg:
            folder = (workFolder as NSString).appendingPathComponent("mount")
            steps.append(.mount(UpdateInstall.attach(archive, at: folder), mountPoint: folder))
            cleanup.append(.detach(UpdateInstall.detach(folder)))
        case .zip:
            folder = (workFolder as NSString).appendingPathComponent("unpacked")
            steps.append(.unpack(UpdateInstall.unzip(archive, into: folder), folder: folder))
        case .tar:
            folder = (workFolder as NSString).appendingPathComponent("unpacked")
            steps.append(.unpack(UpdateInstall.untar(archive, into: folder), folder: folder))
        case .pkg, .app:
            // A package on its own has its own plan; a folder has no signature or checksum to check.
            throw Problem.folderNotCheckable
        }
        steps += [.findPackage(folder: folder, copyTo: package),
                  .checkPackage(UpdateInstall.checkPackage(package), sameTeamAs: candidate.appPath),
                  .open(UpdateInstall.open(["-b", "com.apple.installer", package]))]
        cleanup += [.removeFolder(path: folder), .removeFolder(path: archive)]
        return InstallPlan(steps: steps, cleanup: cleanup)
    }
}

/// The pieces of installing an update that touch the disk, each small enough to test on its own, and the commands the
/// plan runs.
public enum UpdateInstall {
    /// Mounts a disk image read-only, unseen in Finder, opening nothing in it.
    public static func attach(_ image: String, at mountPoint: String) -> ToolCommand {
        ToolCommand(program: "/usr/bin/hdiutil",
                    arguments: ["attach", "-nobrowse", "-readonly", "-noautoopen", "-mountpoint", mountPoint, image],
                    timeout: 300)
    }

    public static func detach(_ mountPoint: String) -> ToolCommand {
        ToolCommand(program: "/usr/bin/hdiutil", arguments: ["detach", mountPoint], timeout: 60)
    }

    /// Unpacks a zip as Finder would, keeping what macOS keeps with each file.
    public static func unzip(_ archive: String, into folder: String) -> ToolCommand {
        ToolCommand(program: "/usr/bin/ditto", arguments: ["-x", "-k", archive, folder], timeout: 600)
    }

    public static func untar(_ archive: String, into folder: String) -> ToolCommand {
        ToolCommand(program: "/usr/bin/tar", arguments: ["-x", "-f", archive, "-C", folder], timeout: 600)
    }

    public static func checkPackage(_ package: String) -> ToolCommand {
        ToolCommand(program: "/usr/sbin/pkgutil", arguments: ["--check-signature", package], timeout: 60)
    }

    public static func open(_ arguments: [String]) -> ToolCommand {
        ToolCommand(program: "/usr/bin/open", arguments: arguments, timeout: 30)
    }

    /// Homebrew's own update of a cask it installed, with its analytics off and without updating itself first.
    public static func brewUpgrade(brew: String, token: String) -> ToolCommand {
        ToolCommand(program: brew, arguments: ["upgrade", "--cask", token],
                    environment: ["HOMEBREW_NO_ANALYTICS": "1", "HOMEBREW_NO_AUTO_UPDATE": "1",
                                  "HOMEBREW_NO_ENV_HINTS": "1"],
                    timeout: 30 * 60)
    }

    /// Whether what `pkgutil --check-signature` printed shows a package signed for distribution by a Developer ID
    /// Installer certificate of `team`, the installed app's team.
    public static func packageIsFromTeam(pkgutilOutput: String, team: String?) -> Bool {
        guard let team, !team.isEmpty else { return false }
        return PackageSignature.parse(pkgutilOutput).isFromDeveloper(team: team)
    }

    /// The one installer package in `folder`: a file ending in .pkg or .mpkg, at the top or in a plain folder up to two
    /// levels in (NordVPN's sits in `exports/`). Never through a link, inside an app or other bundle, or among the
    /// `__MACOSX` copies of resource forks that a ZIP made in Finder holds. Nil when there's none, or more than one,
    /// since then which to open would be a guess.
    public static func findPackage(in folder: String) -> String? {
        let bundles: Set<String> = ["app", "pkg", "mpkg", "bundle", "framework", "plugin", "appex", "xpc", "kext"]
        var found: [String] = []
        var folders = [folder]
        for _ in 0 ..< 3 {
            var inside: [String] = []
            for folder in folders {
                let names = ((try? FileManager.default.contentsOfDirectory(atPath: folder)) ?? []).sorted()
                for entry in names where !entry.hasPrefix(".") && entry != "__MACOSX" {
                    let path = (folder as NSString).appendingPathComponent(entry)
                    let type = (try? FileManager.default.attributesOfItem(atPath: path))?[.type] as? FileAttributeType
                    if type == .typeRegular, ArchiveKind(fileName: entry) == .pkg {
                        found.append(path)
                    } else if type == .typeDirectory, !bundles.contains((entry as NSString).pathExtension.lowercased()) {
                        inside.append(path)
                    }
                }
            }
            folders = inside
        }
        return found.count == 1 ? found[0] : nil
    }

    /// The app with `bundleID` in `folder` or a folder inside it, preferring one called `name`, then one at the top.
    /// Links are never followed: a disk image's link to /Applications would otherwise find the installed copy itself.
    public static func findApp(in folder: String, bundleID: String, name: String? = nil) -> String? {
        var found: [String] = []
        var folders = [folder]
        for _ in 0 ..< 2 {
            var inside: [String] = []
            for folder in folders {
                let names = ((try? FileManager.default.contentsOfDirectory(atPath: folder)) ?? []).sorted()
                for entry in names where !entry.hasPrefix(".") {
                    let path = (folder as NSString).appendingPathComponent(entry)
                    let attributes = try? FileManager.default.attributesOfItem(atPath: path)
                    guard attributes?[.type] as? FileAttributeType == .typeDirectory else { continue }
                    if !entry.lowercased().hasSuffix(".app") {
                        inside.append(path)
                    } else if UpdatableApp.infoDictionary(path)?["CFBundleIdentifier"] as? String == bundleID {
                        found.append(path)
                    }
                }
            }
            folders = inside
        }
        return found.first { ($0 as NSString).lastPathComponent == name } ?? found.first
    }

    /// Swaps what's at `first` and `second` in one step, on the same volume, so neither path is ever empty. Throws the
    /// system's error when it can't: different volumes, say, or one of them missing.
    public static func swap(_ first: String, _ second: String) throws {
        guard renamex_np(first, second, UInt32(RENAME_SWAP)) == 0 else {
            throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
        }
    }

    /// Whether two paths are on the same volume, which swapping needs.
    public static func isSameVolume(_ first: String, _ second: String) -> Bool {
        var one = stat()
        var other = stat()
        return lstat(first, &one) == 0 && lstat(second, &other) == 0 && one.st_dev == other.st_dev
    }

    /// A new, empty folder on the same volume as `installedApp`, from macOS's own place for replacing items, where the
    /// new copy can wait to be swapped in.
    public static func stagingFolder(for installedApp: String) throws -> String {
        try FileManager.default.url(for: .itemReplacementDirectory, in: .userDomainMask,
                                    appropriateFor: URL(fileURLWithPath: installedApp), create: true).path
    }
}
