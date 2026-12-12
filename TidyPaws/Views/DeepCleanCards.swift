import AppKit
import PuggleLink
import SwiftUI
import TidyPawsKit

/// What Deep Clean found beyond what it can clean: how the Mac stands, how HealthyPaws is protecting it, Speed's suggestions
/// and what starts by itself, and apps not opened for a long while. Each opens where it's dealt with.
struct DeepCleanCards: View {
    let model: AppModel

    private struct Spec: Identifiable {
        var id: String
        var symbol: String
        var palette: TilePalette
        var title: String
        var line: String
        var button: String?
        var disabled = false
        var action: () -> Void = {}
    }

    var body: some View {
        let specs = specs
        // Two to a row, each as tall as the one beside it, whatever each has to say.
        Grid(horizontalSpacing: 14, verticalSpacing: 14) {
            ForEach(Array(stride(from: 0, to: specs.count, by: 2)), id: \.self) { start in
                GridRow {
                    ForEach(specs[start ..< min(start + 2, specs.count)]) { card($0) }
                    if start + 1 == specs.count { Color.clear.gridCellUnsizedAxes(.vertical) }
                }
            }
        }
        .fixedSize(horizontal: false, vertical: true)
        .task { model.lookAtProtection() }
    }

    private var specs: [Spec] {
        var all: [Spec] = []
        if let health = model.snapshot?.health.map(HealthLine.afterScan) {
            let help = HealthLine.help(for: health, model: model)
            all.append(Spec(id: "health", symbol: HealthLine.symbol(health.health), palette: HealthLine.palette(health.health),
                            title: "Mac Health: \(health.health.title)", line: HealthLine.reasons(health),
                            button: help?.title, action: help?.action ?? {}))
        }
        all.append(protection)
        all.append(Spec(id: "speed", symbol: Tool.maintenance.symbol, palette: .coral, title: "Speed", line: speedLine,
                        button: "Open Speed") { model.go(.speed) })
        all.append(Spec(id: "apps", symbol: "square.grid.2x2.fill", palette: .blue, title: "Applications", line: appsLine,
                        button: "Open Applications") { model.go(.applications) })
        return all
    }

    /// HealthyPaws: TidyPaws doesn't look for malware, so it says what does, and what it last found.
    private var protection: Spec {
        var spec = Spec(id: "protection", symbol: "shield.lefthalf.filled", palette: .green, title: "Protection", line: "")
        switch model.protection {
        case nil:
            spec.line = "Asking HealthyPaws how it’s protecting your Mac…"
        case .notInstalled:
            spec.line = "TidyPaws tidies, but doesn’t look for malware. HealthyPaws, PuggleSoft’s free protection, does."
            spec.button = "Learn More"
            spec.action = { NSWorkspace.shared.open(AppModel.healthyPawsPage) }
        case .unreachable:
            spec.line = "HealthyPaws didn’t answer. A newer HealthyPaws says here how it’s protecting your Mac."
            spec.button = "Open HealthyPaws"
            spec.action = { model.openHealthyPaws() }
        case let .answered(status):
            let linked = model.healthyPawsConsent.isOn == true
            var parts = [status.protectionOn ? "HealthyPaws is protecting your Mac." : "HealthyPaws’ protection is off."]
            if !status.isReady { parts.append("It’s still getting its virus definitions.") }
            if let threats = status.openThreats, threats > 0 {
                parts.append("\(Words.count(threats, "threat")) \(threats == 1 ? "is" : "are") waiting in HealthyPaws.")
            }
            if status.isScanning == true {
                parts.append("It’s scanning now.")
            } else if let last = status.lastScan {
                let found = last.threats == 0 ? "nothing" : Words.count(last.threats, "threat")
                let when = Words.ago(last.finished).lowercased()
                parts.append("Its last \(last.name), \(when), found \(found).")
            }
            let canScan = status.canQuickScan == true
            if canScan, !linked { parts.append("Work with it to start its Quick Scan from here.") }
            spec.line = parts.joined(separator: " ")
            if (status.openThreats ?? 0) > 0 || !status.protectionOn || !canScan {
                spec.button = "Open HealthyPaws"
                spec.action = { model.openHealthyPaws() }
            } else if linked {
                spec.button = status.isScanning == true ? "Scanning…" : "Quick Scan"
                spec.disabled = status.isScanning == true || model.startingQuickScan
                spec.action = { model.quickScanWithHealthyPaws() }
            } else {
                spec.button = "Work with HealthyPaws"
                spec.action = { model.workWithHealthyPaws(true) }
            }
        }
        return spec
    }

    private var working: Set<Tool> { Set(model.snapshot?.work?.tools ?? []) }

    private var speedLine: String {
        if !working.isDisjoint(with: Tool.speed) { return "Looking at what slows your Mac…" }
        guard let speed = model.speed else { return "Not looked at yet." }
        let suggested = speed.tasks.filter(\.suggested).count
        let starting = speed.items.filter { $0.isDisabled != true }
        let gone = speed.items.filter { $0.programExists == false || $0.kind == .helperTool }.count
        var parts = [suggested == 0 ? "No maintenance suggested" : "\(Words.count(suggested, "task")) suggested",
                     starting.count == 1 ? "1 thing starts by itself" : "\(starting.count) things start by themselves"]
        if gone > 0 { parts.append("\(gone) left behind by apps") }
        return parts.joined(separator: " · ") + "."
    }

    private var appsLine: String {
        if working.contains(.uninstaller) { return "Looking at your apps…" }
        guard let apps = model.apps else { return "Not looked at yet." }
        let now = Date()
        let unused = apps.apps.filter { $0.isUnused(now: now) }
        var parts = [unused.isEmpty ? "Every app opened in the last six months"
                     : "\(Words.count(unused.count, "app")) not opened for six months, "
                        + "\(Words.size(unused.reduce(0) { $0 + $1.appBytes + $1.filesBytes })) in all"]
        if let updates = model.snapshot?.appUpdateCount, updates > 0 {
            parts.append("\(Words.count(updates, "update")) at the last check")
        }
        return parts.joined(separator: " · ") + "."
    }

    private func card(_ spec: Spec) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 12) {
                IconTile(symbol: spec.symbol, palette: spec.palette, size: 36)
                Text(spec.title).font(.headline).foregroundStyle(Theme.onBackdrop).lineLimit(2)
                Spacer(minLength: 0)
            }
            Text(spec.line)
                .font(.callout)
                .foregroundStyle(Theme.onBackdropSecondary)
                .lineLimit(3, reservesSpace: true)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
            if let button = spec.button {
                HStack {
                    Spacer(minLength: 0)
                    Button(button, action: spec.action)
                        .buttonStyle(PillButtonStyle())
                        .disabled(spec.disabled)
                }
            }
        }
        .padding(18)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .backdropCard(radius: 20)
    }
}

/// How the Mac stands, as the menu bar's panel says, in a line for Deep Clean's landing page. The colour is only on the
/// symbol: the words stay white, so they read on every backdrop.
struct HealthLine: View {
    let verdict: HealthVerdict

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 9) {
            Image(systemName: Self.symbol(verdict.health))
                .foregroundStyle(Self.color(verdict.health))
                .accessibilityHidden(true)
            (Text("Your Mac: ") + Text(verdict.health.title).bold()
                + Text(verdict.reasons.first.map { ". \($0.text)" } ?? ". Nothing needs doing."))
                .foregroundStyle(Theme.onBackdrop)
                .fixedSize(horizontal: false, vertical: true)
        }
        .font(.callout)
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .backdropCard(radius: 12)
        .accessibilityElement(children: .combine)
    }

    static func symbol(_ health: Health) -> String {
        switch health {
        case .good: "checkmark.seal.fill"
        case .needsTidy: "sparkles"
        case .needsAttention: "exclamationmark.triangle.fill"
        }
    }

    static func color(_ health: Health) -> Color {
        switch health {
        case .good: Theme.onBackdropAccent
        case .needsTidy: Theme.onBackdropCaution
        case .needsAttention: Theme.onBackdropAlarm
        }
    }

    static func palette(_ health: Health) -> TilePalette {
        switch health {
        case .good: .teal
        case .needsTidy: .amber
        case .needsAttention: .coral
        }
    }

    /// The verdict once Deep Clean has looked: how long ago the last scan was is no longer a reason.
    static func afterScan(_ verdict: HealthVerdict) -> HealthVerdict {
        let reasons = verdict.reasons.filter { $0.kind != .scan }
        return HealthVerdict(health: reasons.map(\.level).max() ?? .good, reasons: reasons)
    }

    /// The first two reasons, in sentences.
    static func reasons(_ verdict: HealthVerdict) -> String {
        guard !verdict.reasons.isEmpty else { return "Nothing needs doing. There’s room on your startup disk." }
        return verdict.reasons.prefix(2).map(\.text).joined(separator: " ")
    }

    /// What the window can do about the first reason it can help with, if any.
    static func help(for verdict: HealthVerdict, model: AppModel) -> (title: String, action: () -> Void)? {
        for reason in verdict.reasons {
            switch reason.kind {
            case .lowSpace: return ("Open Space Map", { model.go(.spaceMap) })
            case .updates: return ("See Updates", {
                    model.go(.applications)
                    model.openUpdater()
                })
            case .unusedApps: return ("See Apps", { model.go(.applications) })
            case .fullDiskAccess: return ("Give Full Disk Access…", { model.showsFullDiskAccess = true })
            case .junk, .trash, .uptime, .battery, .scan: continue
            }
        }
        return nil
    }
}
