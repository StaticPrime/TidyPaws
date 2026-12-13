import SwiftUI
import TidyPawsKit

struct RootView: View {
    @Bindable var model: AppModel
    @Environment(\.openSettings) private var openSettings
    /// The Mac's own light or dark, for what's drawn on panels; the backdrops are dark either way.
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        HStack(spacing: 0) {
            Sidebar(model: model)
            VStack(spacing: 8) {
                HelperBanner(model: model)
                UpdateBanner(model: model)
                page
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .background { SceneBackdrop(page: model.page) }
        .background(HiddenUntilOpened(isOpen: model.hasOpened))
        .environment(\.colorScheme, .dark)
        .frame(minWidth: 1040, minHeight: 640)
        .tint(Theme.tint)
        .animation(.smooth(duration: 0.35), value: model.page)
        .sheet(isPresented: $model.showsFullDiskAccess) { FullDiskAccessView(model: model) }
        .sheet(item: $model.confirming) { cleanUp in ConfirmCleanSheet(model: model, cleanUp: cleanUp) }
        .sheet(item: $model.removingApp) { choice in ConfirmAppRemovalSheet(model: model, choice: choice) }
        .sheet(isPresented: $model.confirmingSpaceTrash) { ConfirmSpaceTrashSheet(model: model) }
        .sheet(item: $model.confirmingCloud) { action in ConfirmCloudSheet(model: model, action: action) }
        .sheet(item: $model.confirmingSpeed) { action in ConfirmSpeedSheet(model: model, action: action) }
        // An update that began as TidyPaws opened shows in the splash screen instead.
        .sheet(isPresented: Binding(get: { model.updater.stage != .idle && !model.updater.isOpeningUpdate },
                                    set: { if !$0 { model.updater.cancel() } })) {
            UpdateSheet(updater: model.updater)
        }
        .alert("TidyPaws", isPresented: Binding(get: { model.problem != nil }, set: { if !$0 { model.problem = nil } })) {
            Button("OK") {}
        } message: {
            Text(model.problem ?? "")
        }
        .onChange(of: model.wantsSettings, initial: true) {
            guard model.wantsSettings else { return }
            model.wantsSettings = false
            openSettings()
        }
    }

    @ViewBuilder private var page: some View {
        switch model.page {
        case .deepClean: CleanupView(model: model, page: .deepClean, colorScheme: colorScheme)
        case .tidyUp: CleanupView(model: model, page: .tidyUp, colorScheme: colorScheme)
        case .speed: SpeedView(model: model, colorScheme: colorScheme)
        case .applications: ApplicationsView(model: model, colorScheme: colorScheme)
        case .clutter: CleanupView(model: model, page: .clutter, colorScheme: colorScheme)
        case .spaceMap: SpaceMapView(model: model, colorScheme: colorScheme)
        case .cloudFolders: CloudFoldersView(model: model, colorScheme: colorScheme)
        case .privacy: CleanupView(model: model, page: .privacy, colorScheme: colorScheme)
        case .tools: ToolsView(model: model)
        case .activity: ActivityView(model: model)
        }
    }
}

/// Said across the top when TidyPaws Helper can't be used.
private struct HelperBanner: View {
    let model: AppModel

    var body: some View {
        switch model.helper {
        case .enabled:
            EmptyView()
        case .needsApproval:
            BackdropNote(symbol: "exclamationmark.triangle.fill",
                         text: "TidyPaws Helper is switched off in System Settings ▸ General ▸ Login Items & Extensions, so TidyPaws can’t scan.") {
                Button("Open Login Items") { HelperRegistration.openLoginItemsSettings() }
                    .buttonStyle(PillButtonStyle())
            }
            .padding(.horizontal, 24)
            .padding(.top, 10)
        case let .failed(reason):
            BackdropNote(symbol: "exclamationmark.triangle.fill", text: "TidyPaws Helper couldn’t be set up: \(reason)")
                .padding(.horizontal, 24)
                .padding(.top, 10)
        }
    }
}
