import Foundation

/// Removes what was chosen of a Clutter scan. Everything goes to the Trash, whole, from where Activity can put it back,
/// once it's checked again that it's still what the scan found. A copy among duplicates goes only if a copy that isn't
/// going is still there with exactly the same bytes, compared byte for byte; or, when the person chose to keep both,
/// it stays where it is and becomes a clone of that copy, so the two share their space.
public struct ClutterRemoval: Sendable {
    public var remover: Remover
    public var keepBoth: KeepBoth

    public init(remover: Remover, keepBoth: KeepBoth) {
        self.remover = remover
        self.keepBoth = keepBoth
    }

    static let everyCopyReason = "Every copy of it was chosen, so this one stayed: TidyPaws always keeps one."
    static let everyPictureReason = "Every picture of its set was chosen, so this one stayed: TidyPaws always keeps one."
    static let unscannedReason = "TidyPaws no longer has the scan that found it. Look again, then choose it."

    /// Removes the items chosen, by id, from `found`. `sharingSpace` is for Duplicates only: each chosen copy is
    /// replaced by a clone of the copy that stays, rather than moved to the Trash. `similar` is Similar Images' scan,
    /// which knows the RAW file or Live Photo movie that goes with each picture: a picture goes with them, or not at all.
    public func remove(_ found: ToolResults, chosen: [String], sharingSpace: Bool = false,
                       similar: SimilarImagesScan? = nil, ledger: Ledger?,
                       now: Date = Date(), progress: (String, Int64) -> Void = { _, _ in },
                       shouldStop: () -> Bool = { false }) throws -> CleanReport {
        var report = CleanReport(tools: [found.tool])
        let ids = Set(chosen)
        var picked: [(group: ResultGroup, item: ResultItem)] = []
        for id in ids.sorted() {
            guard let (group, item) = found.item(id) else {
                report.skipped.append(Skip(path: id, reason: RuleCleaner.unknownReason))
                continue
            }
            picked.append((group, item))
        }
        guard !picked.isEmpty else { return report }
        let planned = picked.flatMap { pick in
            found.tool == .similarImages ? (similar?.trashRequests(for: pick.item.path).map(\.path) ?? []) : [pick.item.path]
        }
        let entry = try ledger?.begin(tool: found.tool, planned: planned, at: now)
        var outcome = Remover.Outcome()
        let keepsCopies = found.tool == .duplicates || found.tool == .similarImages
        for (group, item) in picked {
            if shouldStop() { break }
            progress(item.path, outcome.freed + outcome.trashedBytes)
            guard keepsCopies else {
                outcome.add(remover.remove(item.clutterTrashRequest))
                continue
            }
            // The copy that stays: the first in the group that wasn't chosen, which is the one Smart Select keeps
            // unless the person chose otherwise.
            guard let kept = group.items.first(where: { !ids.contains($0.id) }) else {
                outcome.skipped.append(Skip(path: item.path, reason: found.tool == .duplicates ? Self.everyCopyReason
                                                                                              : Self.everyPictureReason))
                continue
            }
            if found.tool == .duplicates {
                if let reason = DuplicateFinder.reasonToKeep(item.path, keeping: kept.path) {
                    outcome.skipped.append(Skip(path: item.path, reason: reason))
                    continue
                }
                if sharingSpace {
                    switch keepBoth.replace(item.path, withCloneOf: kept.path) {
                    case let .freed(bytes): outcome.freed += bytes
                    case let .refused(skip): outcome.skipped.append(skip)
                    }
                    continue
                }
            } else {
                // A picture that looks like another isn't the same bytes, so the one that stays need only still be
                // there; then the picture goes with its RAW file or movie, or none of them does.
                if FileStatus.of(kept.path) == nil {
                    outcome.skipped.append(Skip(path: item.path, reason: DuplicateFinder.keptGoneReason))
                    continue
                }
                guard let image = similar?.image(at: item.path) else {
                    outcome.skipped.append(Skip(path: item.path, reason: Self.unscannedReason))
                    continue
                }
                if let reason = image.reasonToLeave {
                    outcome.skipped.append(Skip(path: item.path, reason: reason))
                    continue
                }
                for request in image.trashRequests { outcome.add(remover.remove(request)) }
                continue
            }
            outcome.add(remover.remove(item.clutterTrashRequest))
        }
        progress("", outcome.freed + outcome.trashedBytes)
        report.freed = outcome.freed
        report.trashedBytes = outcome.trashedBytes
        report.removedFiles = outcome.removedFiles
        report.trashedItems = outcome.trashed.count
        report.skipped += outcome.skipped
        if let entry { try ledger?.finish(entry, report: report, trashed: outcome.trashed, at: Date()) }
        return report
    }
}
