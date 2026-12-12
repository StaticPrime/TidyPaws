import Foundation

/// "Keep Both, Free the Space": instead of moving a duplicate to the Trash, it's replaced by an APFS clone of the copy
/// that stays. Both names stay where they were, with their own tags, dates, permissions and other details, but the
/// bytes are kept only once, so the space is free straight away and nothing has to be put back.
///
/// The clone is made under a temporary name in the duplicate's folder, checked byte for byte against the duplicate,
/// given the duplicate's details, and only then renamed over it in one step, so at no moment is either name missing
/// or holding anything else. It's only done on one APFS volume, outside cloud folders, for plain files with one name
/// each, and never for anything the never-touch list protects.
public struct KeepBoth: Sendable {
    public enum Outcome: Codable, Sendable, Equatable {
        /// The duplicate is now a clone: about this much was freed.
        case freed(Int64)
        /// It was left as it was, and why.
        case refused(Skip)
    }

    public var neverTouch: NeverTouch

    public init(neverTouch: NeverTouch) {
        self.neverTouch = neverTouch
    }

    static let notAFileReason = "Only plain files can share their space."
    static let otherVolumeReason = "The two copies are on different drives, so they can’t share their space."
    static let notAPFSReason = "Only drives formatted as APFS let copies share their space."
    static let cloudReason = "It’s in a cloud folder, which would upload it again as a new file."
    static let linkedReason = "It has more than one name (a hard link), so it’s left as it is."
    static let ownerReason = "It belongs to another account on this Mac."
    static let alreadyReason = "It already shares its space with the copy you’re keeping."
    static let sameFileReason = "They’re the same file."
    static let keptLockedReason = "The copy you’re keeping is locked, so it can’t lend its space."

    /// Replaces `duplicate` with a clone of `kept`, keeping everything about `duplicate` but where its bytes live.
    public func replace(_ duplicate: String, withCloneOf kept: String) -> Outcome {
        let duplicate = NeverTouch.canonical(duplicate)
        let kept = NeverTouch.canonical(kept)
        func refuse(_ reason: String) -> Outcome { .refused(Skip(path: duplicate, reason: reason)) }

        if let reason = neverTouch.reason(for: duplicate) { return refuse(reason) }
        guard NeverTouch.isPlain(kept) else { return refuse(NeverTouch.pathReason) }
        guard let before = FileStatus.of(duplicate) else { return refuse(Remover.goneReason) }
        guard let original = FileStatus.of(kept) else { return refuse(DuplicateFinder.keptGoneReason) }
        if before.isLink || original.isLink { return refuse(Remover.linkReason) }
        guard before.isFile, original.isFile else { return refuse(Self.notAFileReason) }
        if before.device == original.device, before.inode == original.inode { return refuse(Self.sameFileReason) }
        if before.isProtected { return refuse(Remover.protectedReason) }
        // A clone takes its source's flags, and a locked clone couldn't be renamed or taken away again.
        if original.isProtected { return refuse(Self.keptLockedReason) }
        if before.isDataless || original.isDataless { return refuse(Remover.cloudReason) }
        if before.links > 1 || original.links > 1 { return refuse(Self.linkedReason) }
        guard before.device == original.device else { return refuse(Self.otherVolumeReason) }
        let folder = (duplicate as NSString).deletingLastPathComponent
        guard Self.isAPFS(folder) else { return refuse(Self.notAPFSReason) }
        if isInCloudFolder(duplicate) || isInCloudFolder(kept) { return refuse(Self.cloudReason) }
        // Only root may give a file away, so one that isn't this account's would end up this account's.
        if before.owner != geteuid(), geteuid() != 0 { return refuse(Self.ownerReason) }
        guard before.size == original.size else { return refuse(DuplicateFinder.differentReason) }
        let clones = (CloneInfo.of(duplicate), CloneInfo.of(kept))
        if let one = clones.0, let other = clones.1, one.cloneID == other.cloneID { return refuse(Self.alreadyReason) }
        let freed = min(clones.0?.privateSize ?? before.allocated, before.allocated)

        let temporary = folder + "/.\(Clutter.name(duplicate)).tidypaws-\(UUID().uuidString)"
        guard clonefile(kept, temporary, UInt32(CLONE_NOFOLLOW | CLONE_NOOWNERCOPY)) == 0 else {
            return refuse(Self.errorReason("The clone couldn’t be made", errno))
        }
        // From here on, anything that goes wrong takes the clone away again and leaves the duplicate as it was.
        // The clone is what will stand in for the duplicate, so it's the clone that's compared.
        guard DuplicateFinder.verifyIdentical(temporary, duplicate) else {
            Self.discard(temporary)
            return refuse(DuplicateFinder.differentReason)
        }
        if let problem = Self.copyDetails(of: duplicate, before, to: temporary) {
            Self.discard(temporary)
            return refuse(problem)
        }
        // Nothing may have changed the duplicate since it was compared.
        guard let now = FileStatus.of(duplicate), now.isUnchanged(since: before) else {
            Self.discard(temporary)
            return refuse(Remover.changedReason)
        }
        guard rename(temporary, duplicate) == 0 else {
            let error = errno
            Self.discard(temporary)
            return refuse(Self.errorReason("It couldn’t be replaced", error))
        }
        return .freed(freed)
    }

    /// Attributes macOS keeps for itself, which it may not let an app change: the clone keeps what macOS gave it
    /// where that's so.
    static let systemManaged: Set<String> = ["com.apple.provenance", "com.apple.macl", "com.apple.rootless"]

    /// Gives the clone everything that made the duplicate itself: its extended attributes (Finder tags, comments,
    /// quarantine, where it came from), owner, group, permissions, flags and dates, and last its ACL, which may forbid
    /// changing any of the rest. Says what went wrong, if anything did.
    static func copyDetails(of source: String, _ status: FileStatus, to target: String) -> String? {
        // The clone starts with the kept file's attributes, which aren't the duplicate's.
        guard let theirs = ExtendedAttributes.names(target), let mine = ExtendedAttributes.names(source) else {
            return errorReason("Its details couldn’t be read", errno)
        }
        for name in theirs where !ExtendedAttributes.remove(name, from: target) && !systemManaged.contains(name) {
            return errorReason("Its details couldn’t be copied", errno)
        }
        for name in mine {
            guard let value = ExtendedAttributes.value(name, of: source) else {
                return errorReason("Its details couldn’t be read", errno)
            }
            if !ExtendedAttributes.set(name, value, on: target), !systemManaged.contains(name) {
                return errorReason("Its details couldn’t be copied", errno)
            }
        }
        if let clone = FileStatus.of(target), clone.owner != status.owner || clone.group != status.group {
            guard lchown(target, status.owner, status.group) == 0 else {
                return errorReason("Its owner couldn’t be kept", errno)
            }
        }
        // After the owner: changing that clears the set-ID bits.
        guard lchmod(target, status.mode & 0o7777) == 0 else { return errorReason("Its permissions couldn’t be kept", errno) }
        // Only what a person sets: hidden, and left out of backups. Locked files were turned away earlier, and
        // compression belongs to the clone's own blocks.
        let personal = UInt32(UF_HIDDEN | UF_NODUMP)
        if let clone = FileStatus.of(target), clone.flags & personal != status.flags & personal {
            guard lchflags(target, (clone.flags & ~personal) | (status.flags & personal)) == 0 else {
                return errorReason("Its details couldn’t be copied", errno)
            }
        }
        guard setTimes(of: target, created: status.created, modified: status.modified, accessed: status.accessed) else {
            return errorReason("Its dates couldn’t be kept", errno)
        }
        // Finder's Date Added: kept where the disk lets it be set, and otherwise it says when the space was freed.
        if let added = FileStatus.addedTime(source) { _ = setAddedTime(of: target, added) }
        // Setting an ACL moves none of the dates.
        guard copyACL(from: source, to: target) else { return errorReason("Its permissions couldn’t be copied", errno) }
        return nil
    }

    /// Gives `target` the ACL of `source`, or none if `source` has none.
    static func copyACL(from source: String, to target: String) -> Bool {
        if let acl = acl_get_link_np(source, ACL_TYPE_EXTENDED) {
            defer { acl_free(UnsafeMutableRawPointer(acl)) }
            return acl_set_link_np(target, ACL_TYPE_EXTENDED, acl) == 0
        }
        guard errno == ENOENT else { return false }
        guard let inherited = acl_get_link_np(target, ACL_TYPE_EXTENDED) else { return true }
        acl_free(UnsafeMutableRawPointer(inherited))
        guard let empty = acl_init(0) else { return false }
        defer { acl_free(UnsafeMutableRawPointer(empty)) }
        return acl_set_link_np(target, ACL_TYPE_EXTENDED, empty) == 0
    }

    /// Sets when a file was made, last changed and last read, all at once.
    static func setTimes(of path: String, created: timespec, modified: timespec, accessed: timespec) -> Bool {
        var request = attrlist()
        request.bitmapcount = u_short(ATTR_BIT_MAP_COUNT)
        // In the order of their bits, which is the order they're packed in.
        request.commonattr = attrgroup_t(ATTR_CMN_CRTIME) | attrgroup_t(ATTR_CMN_MODTIME) | attrgroup_t(ATTR_CMN_ACCTIME)
        var times = [created, modified, accessed]
        return times.withUnsafeMutableBytes { raw in
            setattrlist(path, &request, raw.baseAddress, raw.count, UInt32(FSOPT_NOFOLLOW))
        } == 0
    }

    static func setAddedTime(of path: String, _ date: Date) -> Bool {
        var request = attrlist()
        request.bitmapcount = u_short(ATTR_BIT_MAP_COUNT)
        request.commonattr = attrgroup_t(bitPattern: ATTR_CMN_ADDEDTIME)
        let seconds = date.timeIntervalSince1970.rounded(.down)
        var time = timespec(tv_sec: Int(seconds), tv_nsec: Int((date.timeIntervalSince1970 - seconds) * 1e9))
        return withUnsafeMutableBytes(of: &time) { raw in
            setattrlist(path, &request, raw.baseAddress, raw.count, UInt32(FSOPT_NOFOLLOW))
        } == 0
    }

    /// Takes a half-made clone away: it's TidyPaws' own, made a moment ago under a name nobody else uses.
    static func discard(_ path: String) {
        if let status = FileStatus.of(path), status.isFile {
            let compressed = UInt32(UF_COMPRESSED)
            if status.flags & ~compressed != 0 { lchflags(path, status.flags & compressed) }
            // An ACL copied from the duplicate may forbid removing it.
            if let empty = acl_init(0) {
                acl_set_link_np(path, ACL_TYPE_EXTENDED, empty)
                acl_free(UnsafeMutableRawPointer(empty))
            }
            unlink(path)
        }
    }

    static func isAPFS(_ folder: String) -> Bool {
        var info = statfs()
        guard statfs(folder, &info) == 0 else { return false }
        let type = withUnsafeBytes(of: info.f_fstypename) { raw in
            String(decoding: raw.prefix { $0 != 0 }, as: UTF8.self)
        }
        return type == "apfs"
    }

    /// iCloud Drive and the folders of other cloud apps: replacing a file there makes the app upload it again.
    func isInCloudFolder(_ path: String) -> Bool {
        ["Library/Mobile Documents", "Library/CloudStorage"].contains { Clutter.isWithin(path, neverTouch.home + "/" + $0) }
    }

    static func errorReason(_ what: String, _ error: Int32) -> String {
        error == 0 ? "\(what)." : "\(what) (\(String(cString: strerror(error))))."
    }
}
