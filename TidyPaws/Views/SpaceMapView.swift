import SwiftUI
import TidyPawsKit

/// Space Map: pick a disk or folder, watch it measured, then see what takes the space as bubbles, a folder at a
/// time, with a list beside them to tick what can go to the Trash.
struct SpaceMapView: View {
    let model: AppModel
    /// The Mac's own light or dark, for the list's panel.
    let colorScheme: ColorScheme

    var body: some View {
        Group {
            if model.snapshot == nil {
                WakingScene()
            } else if let work = model.snapshot?.work, work.tools.contains(.spaceMap) {
                WorkingScene(model: model, page: .spaceMap, work: work)
            } else if let summary = model.snapshot?.spaceMap {
                if let level = model.spaceLevel {
                    SpaceMapScene(model: model, summary: summary, level: level, colorScheme: colorScheme)
                } else {
                    ProgressView().controlSize(.large).frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            } else {
                SpaceLanding(model: model)
            }
        }
        .transition(.opacity)
    }
}

/// What Space Map does, and the disks and folders it can look at.
private struct SpaceLanding: View {
    let model: AppModel
    @State private var targets = SpaceTarget.all()

    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 56) {
                PugDisc(size: 270)
                words
            }
            HStack(spacing: 36) {
                PugDisc(size: 200)
                words
            }
        }
        .padding(.horizontal, 36)
        .padding(.vertical, 24)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .onAppear { targets = SpaceTarget.all() }
    }

    private var words: some View {
        VStack(alignment: .leading, spacing: 22) {
            VStack(alignment: .leading, spacing: 10) {
                Text("Space Map")
                    .font(.system(size: 46, weight: .bold, design: .rounded))
                    .foregroundStyle(Theme.onBackdrop)
                    .accessibilityAddTraits(.isHeader)
                Text(AppModel.Page.spaceMap.purpose)
                    .font(.title3)
                    .foregroundStyle(Theme.onBackdropSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            VStack(spacing: 10) {
                ForEach(targets) { target in
                    Button { model.mapSpace(target.path) } label: { TargetRow(target: target) }
                        .buttonStyle(.plain)
                        .accessibilityLabel("Look at \(target.name)")
                }
            }
            HStack(spacing: 12) {
                Button("Choose a Folder…") { model.chooseSpaceFolder() }
                    .buttonStyle(PillButtonStyle())
                if let access = model.snapshot?.access, !access.fullDiskAccess {
                    Button { model.showsFullDiskAccess = true } label: {
                        Label("Give Full Disk Access…", systemImage: "lock.fill")
                    }
                    .buttonStyle(PillButtonStyle())
                    .help("Without it, macOS keeps some folders from TidyPaws, and their space shows as System Data")
                }
            }
            Text("Measuring only reads the names and sizes of what’s on the disk. Nothing is opened, and nothing in iCloud is downloaded.")
                .font(.callout)
                .foregroundStyle(Theme.onBackdropSecondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: 440, alignment: .leading)
    }
}

/// A disk or folder to look at, with how full it is.
private struct TargetRow: View {
    let target: SpaceTarget

    var body: some View {
        HStack(spacing: 14) {
            Image(nsImage: FileIcons.icon(target.path))
                .resizable()
                .frame(width: 36, height: 36)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 5) {
                HStack {
                    Text(target.name).font(.headline).foregroundStyle(Theme.onBackdrop)
                    Spacer(minLength: 8)
                    if let total = target.total, let available = target.available {
                        Text("\(Words.size(available)) free of \(Words.size(total))")
                            .font(.callout)
                            .monospacedDigit()
                            .foregroundStyle(Theme.onBackdropSecondary)
                    } else {
                        Text("Your files, settings and app data").font(.callout).foregroundStyle(Theme.onBackdropSecondary)
                    }
                }
                if let total = target.total, let available = target.available, total > 0 {
                    GeometryReader { proxy in
                        Capsule().fill(.white.opacity(0.14))
                            .overlay(alignment: .leading) {
                                Capsule().fill(.white.opacity(0.75))
                                    .frame(width: proxy.size.width * CGFloat(total - available) / CGFloat(total))
                            }
                    }
                    .frame(height: 6)
                }
            }
            Image(systemName: "chevron.right")
                .font(.body.weight(.semibold))
                .foregroundStyle(Theme.onBackdropSecondary)
        }
        .padding(14)
        .backdropCard(radius: 16)
        .contentShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
    }
}

/// A walk, open at one folder: bubbles on the left, the list on the right, and the disk's space along the foot.
private struct SpaceMapScene: View {
    let model: AppModel
    let summary: SpaceMapSummary
    let level: SpaceMapLevel
    let colorScheme: ColorScheme

    var body: some View {
        VStack(spacing: 12) {
            top
            notes
            HStack(spacing: 14) {
                BubbleChart(model: model, level: level)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                SpaceList(model: model, level: level)
                    .environment(\.colorScheme, colorScheme)
                    .frame(width: 380)
            }
            SpaceFoot(model: model, summary: summary)
        }
        .padding(.horizontal, 20)
        .padding(.top, 34)
        .padding(.bottom, 16)
        .overlay(alignment: .top) { SceneTitle("Space Map") }
    }

    private var top: some View {
        HStack(spacing: 12) {
            Button { model.dismiss(.spaceMap) } label: {
                Label("Start Over", systemImage: "arrow.counterclockwise")
                    .font(.body.weight(.medium))
                    .foregroundStyle(Theme.onBackdrop)
            }
            .buttonStyle(.plain)
            .help("Close this map and pick another disk or folder")
            Spacer(minLength: 12)
            Trail(model: model, trail: level.trail)
            Spacer(minLength: 12)
            Button { model.mapSpace(summary.root) } label: {
                Label("Look Again", systemImage: "arrow.clockwise")
                    .font(.body.weight(.medium))
                    .foregroundStyle(Theme.onBackdrop)
            }
            .buttonStyle(.plain)
            .help("Measure \(summary.name) again")
        }
    }

    @ViewBuilder private var notes: some View {
        if let report = model.snapshot?.cleaned, report.tools.contains(.spaceMap) {
            BackdropNote(symbol: report.skipped.isEmpty ? "checkmark.circle.fill" : "exclamationmark.circle.fill",
                         text: Self.said(report)) {
                Button("OK") { model.perform(.dismiss([.spaceMap])) }.buttonStyle(PillButtonStyle())
            }
        }
        if summary.isPartial {
            BackdropNote(symbol: "pause.circle.fill", text: "Measuring was stopped before it was through, so some folders show less than they hold.")
        }
        if !summary.unreadable.isEmpty {
            BackdropNote(symbol: "lock.fill",
                         text: "TidyPaws couldn’t look inside \(Words.count(summary.unreadable.count, "folder")), so what’s in them isn’t shown. Full Disk Access lets it see more.") {
                if model.snapshot?.access.fullDiskAccess == false {
                    Button("Full Disk Access…") { model.showsFullDiskAccess = true }.buttonStyle(PillButtonStyle())
                }
            }
        }
    }

    static func said(_ report: CleanReport) -> String {
        var words = report.trashedItems > 0
            ? "\(Words.count(report.trashedItems, "item")), \(Words.size(report.trashedBytes)), went to the Trash. The space is free once the Trash is emptied."
            : "Nothing was moved to the Trash."
        if let skip = report.skipped.first {
            words += report.skipped.count == 1 ? " \((skip.path as NSString).lastPathComponent) was left: \(skip.reason)"
                : " \(report.skipped.count) were left, such as \((skip.path as NSString).lastPathComponent): \(skip.reason)"
        }
        return words
    }
}

/// The way down from where the walk started, each step a button back up.
private struct Trail: View {
    let model: AppModel
    let trail: [SpaceMapCrumb]

    var body: some View {
        HStack(spacing: 4) {
            ForEach(Array(trail.enumerated()), id: \.offset) { index, crumb in
                if index > 0 {
                    Image(systemName: "chevron.right")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(Theme.onBackdropSecondary)
                        .accessibilityHidden(true)
                }
                let last = index == trail.count - 1
                Button(crumb.name) { model.openSpace(crumb.path) }
                    .buttonStyle(.plain)
                    .font(last ? .headline : .body)
                    .foregroundStyle(last ? Theme.onBackdrop : Theme.onBackdropSecondary)
                    .lineLimit(1)
                    .disabled(last)
            }
        }
        .truncationMode(.middle)
    }
}

/// The folder's contents as bubbles, by size. Clicking a folder opens it; clicking anything else ticks it.
private struct BubbleChart: View {
    let model: AppModel
    let level: SpaceMapLevel
    @State private var hovered: String?

    private var entries: [SpaceMapEntry] { level.children.filter { $0.bytes > 0 } }

    var body: some View {
        GeometryReader { proxy in
            let entries = entries
            let layout = CirclePacking.pack(entries.map { Double($0.bytes) }, width: proxy.size.width,
                                            height: proxy.size.height, padding: 3)
            ZStack(alignment: .topLeading) {
                Canvas { context, _ in
                    let outer = layout.enclosing
                    context.fill(Path(ellipseIn: rect(outer)), with: .color(.white.opacity(0.05)))
                    for (index, pair) in zip(entries, layout.circles).enumerated() {
                        let (entry, circle) = pair
                        guard circle.r > 0.5 else { continue }
                        let shape = Path(ellipseIn: rect(circle))
                        context.fill(shape, with: .color(fill(entry, index: index)))
                        let chosen = model.isChosen(entry)
                        if chosen {
                            context.stroke(shape, with: .color(.white), lineWidth: 3)
                        } else if entry.id == hovered {
                            context.stroke(shape, with: .color(.white.opacity(0.8)), lineWidth: 2)
                        } else {
                            context.stroke(shape, with: .color(.white.opacity(0.22)), lineWidth: 1)
                        }
                        if entry.isProtected, !entry.hasChildren {
                            context.stroke(shape.strokedPath(StrokeStyle(lineWidth: 1, dash: [3, 3])),
                                           with: .color(.white.opacity(0.5)))
                        }
                        label(entry, circle, chosen: chosen, in: &context)
                    }
                }
                if let entry = entries.first(where: { $0.id == hovered }) {
                    HoverCard(entry: entry, chosen: model.isChosen(entry), inChosen: entry.path.flatMap(model.containingChoice) != nil)
                        .padding(6)
                        .allowsHitTesting(false)
                }
            }
            .contentShape(Rectangle())
            .onContinuousHover(coordinateSpace: .local) { phase in
                switch phase {
                case let .active(point): hovered = hit(point, entries, layout)?.id
                case .ended: hovered = nil
                }
            }
            .onTapGesture(coordinateSpace: .local) { point in
                guard let entry = hit(point, entries, layout) else { return }
                if entry.hasChildren, let path = entry.path { model.openSpace(path) } else { model.toggle(entry) }
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("\(level.entry.name): \(Words.size(level.entry.bytes))")
            .accessibilityHint("The same items are listed beside the bubbles")
        }
    }

    private func rect(_ circle: PackedCircle) -> CGRect {
        CGRect(x: circle.x - circle.r, y: circle.y - circle.r, width: circle.r * 2, height: circle.r * 2)
    }

    /// Folders in colours of their own; files, packages and what's together paler.
    private func fill(_ entry: SpaceMapEntry, index: Int) -> Color {
        // A folder kept itself, such as Documents, can still be looked inside.
        if entry.isProtected, !entry.hasChildren { return .white.opacity(0.12) }
        switch entry.kind {
        case .folder: return TilePalette.at(index).top.opacity(0.78)
        case .package: return TilePalette.at(index).bottom.opacity(0.62)
        case .file: return .white.opacity(0.3)
        case .smallerItems: return .white.opacity(0.14)
        }
    }

    /// The name and size, where the bubble is big enough to hold them.
    private func label(_ entry: SpaceMapEntry, _ circle: PackedCircle, chosen: Bool, in context: inout GraphicsContext) {
        guard circle.r >= 26 else { return }
        let width = circle.r * 1.6
        let fontSize: CGFloat = circle.r > 80 ? 14 : 11
        var name = context.resolve(Text(entry.name).font(.system(size: fontSize, weight: .semibold)).foregroundStyle(.white))
        var title = entry.name
        while name.measure(in: CGSize(width: CGFloat.greatestFiniteMagnitude, height: 40)).width > width, title.count > 3 {
            title = String(title.dropLast(2))
            name = context.resolve(Text(title + "…").font(.system(size: fontSize, weight: .semibold)).foregroundStyle(.white))
        }
        let size = context.resolve(Text(Words.size(entry.bytes)).font(.system(size: fontSize - 1)).foregroundStyle(.white.opacity(0.85)))
        let centre = CGPoint(x: circle.x, y: circle.y)
        context.draw(name, at: CGPoint(x: centre.x, y: centre.y - fontSize * 0.6))
        context.draw(size, at: CGPoint(x: centre.x, y: centre.y + fontSize * 0.7))
        if chosen {
            context.draw(context.resolve(Text(Image(systemName: "checkmark.circle.fill")).font(.system(size: 16)).foregroundStyle(.white)),
                         at: CGPoint(x: centre.x, y: centre.y - fontSize * 2))
        }
    }

    private func hit(_ point: CGPoint, _ entries: [SpaceMapEntry], _ layout: CircleLayout) -> SpaceMapEntry? {
        for (entry, circle) in zip(entries, layout.circles) where circle.r > 0 {
            let dx = point.x - circle.x, dy = point.y - circle.y
            if dx * dx + dy * dy <= circle.r * circle.r { return entry }
        }
        return nil
    }
}

/// What the pointer rests on.
private struct HoverCard: View {
    let entry: SpaceMapEntry
    let chosen: Bool
    let inChosen: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(entry.name).font(.headline).lineLimit(1)
            Text(Words.size(entry.bytes)).monospacedDigit()
            Text(hint).font(.caption).foregroundStyle(Theme.onBackdropSecondary)
        }
        .foregroundStyle(Theme.onBackdrop)
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(.black.opacity(0.45)))
        .frame(maxWidth: 280, alignment: .leading)
    }

    private var hint: String {
        if entry.hasChildren { return entry.isProtected ? "Click to look inside: the folder itself stays" : "Click to look inside" }
        if entry.isProtected { return "Protected: TidyPaws leaves it alone" }
        if entry.kind == .smallerItems { return "Many small items, together" }
        if inChosen { return "Going with the folder it’s in" }
        return chosen ? "Ticked: click to untick" : "Click to tick"
    }
}

/// The folder's contents as a list, largest first, to tick or open.
private struct SpaceList: View {
    let model: AppModel
    let level: SpaceMapLevel

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 10) {
                if level.trail.count > 1 {
                    Button { model.openSpace(level.trail[level.trail.count - 2].path) } label: {
                        Image(systemName: "chevron.left")
                            .font(.body.weight(.semibold))
                            .foregroundStyle(Theme.accentText)
                    }
                    .buttonStyle(.plain)
                    .help("Up one folder")
                    .accessibilityLabel("Up one folder")
                }
                VStack(alignment: .leading, spacing: 1) {
                    Text(level.entry.name).font(.headline).lineLimit(1).truncationMode(.middle)
                    Text("\(Words.size(level.entry.bytes)) in \(Words.count(level.entry.items, "file"))"
                         + (level.entry.cloudBytes > 0 ? ", and \(Words.size(level.entry.cloudBytes)) only in the cloud" : ""))
                        .font(.callout)
                        .monospacedDigit()
                        .foregroundStyle(Theme.textSecondary)
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 16)
            .frame(height: 56)
            Divider()
            if level.children.isEmpty {
                ContentUnavailableView("Nothing Here", systemImage: "folder", description: Text("This folder is empty."))
                    .frame(maxHeight: .infinity)
            } else {
                ScrollView {
                    LazyVStack(spacing: 0) {
                        ForEach(level.children) { entry in
                            SpaceRow(model: model, entry: entry)
                            Divider().padding(.leading, 74)
                        }
                    }
                }
            }
        }
        .foregroundStyle(Theme.textPrimary)
        .background(Theme.surface)
        .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(.white.opacity(0.08)))
        .shadow(color: .black.opacity(0.3), radius: 18, y: 8)
    }
}

private struct SpaceRow: View {
    let model: AppModel
    let entry: SpaceMapEntry

    private var inChosen: Bool { entry.path.flatMap(model.containingChoice) != nil }

    var body: some View {
        HStack(spacing: 10) {
            Toggle(isOn: Binding(get: { model.isChosen(entry) || inChosen }, set: { _ in model.toggle(entry) })) {
                Text(entry.name)
            }
            .toggleStyle(TickBoxStyle())
            .disabled(!entry.canBeSelected || inChosen)
            .opacity(entry.canBeSelected ? 1 : 0.35)
            Group {
                if let path = entry.path {
                    Image(nsImage: FileIcons.icon(path)).resizable().interpolation(.high)
                } else {
                    Image(systemName: "square.grid.3x3.fill").resizable().scaledToFit().padding(5)
                        .foregroundStyle(Theme.textSecondary)
                }
            }
            .frame(width: 30, height: 30)
            .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 1) {
                Text(entry.name).font(.body.weight(.medium)).lineLimit(1).truncationMode(.middle)
                if let note {
                    Text(note).font(.caption).foregroundStyle(Theme.textSecondary).lineLimit(1)
                }
            }
            Spacer(minLength: 6)
            Text(entry.bytes == 0 && entry.cloudBytes > 0 ? "In the cloud" : Words.size(entry.bytes))
                .monospacedDigit()
                .foregroundStyle(Theme.textSecondary)
            if entry.hasChildren, let path = entry.path {
                Button { model.openSpace(path) } label: {
                    Image(systemName: "chevron.right")
                        .font(.body.weight(.semibold))
                        .foregroundStyle(Theme.accentText)
                }
                .buttonStyle(.plain)
                .help("Look inside")
                .accessibilityLabel("Look inside \(entry.name)")
            } else {
                Color.clear.frame(width: 10)
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 7)
        .contentShape(Rectangle())
        .onTapGesture(count: 2) { if entry.hasChildren, let path = entry.path { model.openSpace(path) } }
        .onTapGesture { model.toggle(entry) }
        .contextMenu {
            if let path = entry.path {
                Button("Show in Finder") { model.reveal(path) }
                if entry.hasChildren { Button("Look Inside") { model.openSpace(path) } }
            }
        }
    }

    private var note: String? {
        if entry.isProtected, entry.hasChildren { return "The folder stays; what’s in it can go" }
        if entry.isProtected { return "Protected: TidyPaws leaves it alone" }
        if entry.isUnreadable { return "Couldn’t look inside, so it may hold more" }
        if entry.isInCloud { return "Only in the cloud" }
        if entry.kind == .smallerItems { return "Together, as each is small" }
        if entry.kind == .folder || entry.kind == .package { return Words.count(entry.items, "file") }
        return nil
    }
}

/// The disk's space along the foot, and what's ticked.
private struct SpaceFoot: View {
    let model: AppModel
    let summary: SpaceMapSummary

    var body: some View {
        let chosen = model.spaceChosenBytes
        HStack(spacing: 18) {
            if let volume = summary.volume, volume.total > 0 {
                VStack(alignment: .leading, spacing: 6) {
                    SpaceBar(volume: volume, chosen: chosen)
                        .frame(height: 10)
                    let keys = Self.keys(volume, chosen: chosen)
                    // On one line when there's room, else two; never a key broken in half.
                    ViewThatFits(in: .horizontal) {
                        HStack(spacing: 14) { ForEach(keys.indices, id: \.self) { key(keys[$0]) } }
                        VStack(alignment: .leading, spacing: 4) {
                            HStack(spacing: 14) { ForEach(0..<min(2, keys.count), id: \.self) { key(keys[$0]) } }
                            HStack(spacing: 14) { ForEach(min(2, keys.count)..<keys.count, id: \.self) { key(keys[$0]) } }
                        }
                    }
                    if summary.systemData > 0 {
                        Text("\(Words.size(summary.systemData)) of what’s used wasn’t found by measuring: macOS’s own files, Time Machine’s snapshots, other volumes on the disk, and folders TidyPaws couldn’t look inside. It shows as System Data in System Settings.")
                            .font(.caption)
                            .foregroundStyle(Theme.onBackdropSecondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
            } else {
                Text("\(summary.name): \(Words.size(summary.bytes)) in \(Words.count(summary.items, "file"))"
                     + (chosen > 0 ? ". \(Words.size(chosen)) ticked." : "."))
                    .font(.headline)
                    .monospacedDigit()
                    .foregroundStyle(Theme.onBackdrop)
            }
            Spacer(minLength: 12)
            PawButton(chosen == 0 ? "Move to Trash" : "Move \(Words.size(chosen)) to Trash") {
                model.confirmingSpaceTrash = true
            }
            .disabled(model.spaceChosen.isEmpty)
        }
        .padding(16)
        .backdropCard(radius: 18)
    }

    private static func keys(_ volume: VolumeSpace, chosen: Int64) -> [(color: Color, title: String, bytes: Int64)] {
        var keys: [(color: Color, title: String, bytes: Int64)] = [(.white.opacity(0.8), "Used", volume.used)]
        if volume.purgeable > 0 { keys.append((.white.opacity(0.45), "Purgeable, about", volume.purgeable)) }
        keys.append((.white.opacity(0.16), "Free", volume.available))
        if chosen > 0 { keys.append((Theme.glow, "Ticked", chosen)) }
        return keys
    }

    private func key(_ key: (color: Color, title: String, bytes: Int64)) -> some View {
        HStack(spacing: 6) {
            Circle().fill(key.color).frame(width: 9, height: 9).accessibilityHidden(true)
            Text("\(key.title) \(Words.size(key.bytes))")
                .font(.callout)
                .monospacedDigit()
                .foregroundStyle(Theme.onBackdropSecondary)
        }
        .fixedSize()
    }
}

/// Used, purgeable and free, with what's ticked lit up at the end of what's used.
private struct SpaceBar: View {
    let volume: VolumeSpace
    let chosen: Int64

    var body: some View {
        GeometryReader { proxy in
            let total = CGFloat(max(volume.total, 1))
            let width = proxy.size.width
            let used = width * CGFloat(volume.used) / total
            let purgeable = width * CGFloat(volume.purgeable) / total
            let ticked = min(used, width * CGFloat(chosen) / total)
            ZStack(alignment: .leading) {
                Capsule().fill(.white.opacity(0.16))
                Rectangle().fill(.white.opacity(0.45)).frame(width: used + purgeable)
                Rectangle().fill(.white.opacity(0.8)).frame(width: used)
                Rectangle().fill(Theme.glow).frame(width: ticked).offset(x: used - ticked)
            }
            .clipShape(Capsule())
        }
        .accessibilityElement()
        .accessibilityLabel("\(Words.size(volume.used)) used, about \(Words.size(volume.purgeable)) purgeable, \(Words.size(volume.available)) free")
    }
}

/// Asks before moving what's ticked in Space Map to the Trash.
struct ConfirmSpaceTrashSheet: View {
    let model: AppModel
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        let chosen = model.spaceChosen.values.sorted { $0.bytes > $1.bytes }
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 14) {
                Pug(size: 64)
                VStack(alignment: .leading, spacing: 4) {
                    Text("Move \(Words.size(model.spaceChosenBytes)) to the Trash?").font(.title2.bold())
                    Text("\(Words.count(chosen.count, "item")) from Space Map.")
                        .foregroundStyle(Theme.textSecondary)
                }
            }
            VStack(alignment: .leading, spacing: 6) {
                ForEach(chosen.prefix(6), id: \.id) { entry in
                    HStack {
                        Text(entry.name).lineLimit(1).truncationMode(.middle)
                        Spacer()
                        Text(Words.size(entry.bytes)).monospacedDigit().foregroundStyle(Theme.textSecondary)
                    }
                }
                if chosen.count > 6 {
                    Text("and \(Words.count(chosen.count - 6, "more"))").foregroundStyle(Theme.textSecondary)
                }
            }
            .padding(12)
            .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Theme.canvas))
            Label("They’ll go to the Trash, and the space is free once it’s emptied. Activity can put them back until then.",
                  systemImage: "trash")
                .fixedSize(horizontal: false, vertical: true)
            if chosen.contains(where: { $0.name.hasSuffix(".app") }) {
                Label("To remove an app with everything it keeps around the Mac, use the Uninstaller in Applications instead.",
                      systemImage: "app.badge.checkmark")
                    .fixedSize(horizontal: false, vertical: true)
            }
            Text("Each item is checked again just before it goes. Anything TidyPaws protects is left.")
                .font(.callout)
                .foregroundStyle(Theme.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
            HStack {
                Spacer()
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Move to Trash") { model.trashSpaceChosen() }
                    .glassButton(prominent: true)
                    .keyboardShortcut(.defaultAction)
            }
        }
        .labelStyle(SheetLineStyle())
        .padding(24)
        .frame(width: 480)
    }
}
