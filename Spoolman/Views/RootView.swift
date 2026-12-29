// Spoolman for iOS. Copyright (c) 2026 Shikkie. Personal use and modification allowed;
// no redistribution of modified versions; revenue-generating use needs a license. See LICENSE.

import SwiftUI
import SpoolmanKit

/// The app's sections on iPhone, in tab order.
enum AppSection: String, CaseIterable, Identifiable, Hashable {
    case spools, filaments, vendors, settings

    var id: String { rawValue }

    var title: String {
        switch self {
        case .spools: return "Spools"
        case .filaments: return "Filaments"
        case .vendors: return "Vendors"
        case .settings: return "Settings"
        }
    }

    var systemImage: String {
        switch self {
        case .spools: return "circle.circle"
        case .filaments: return "circle.hexagongrid"
        case .vendors: return "building.2"
        case .settings: return "gearshape"
        }
    }
}

/// Onboarding when there is no server; otherwise tabs on iPhone, and the spool list beside the
/// spool detail on iPad.
struct RootView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.horizontalSizeClass) private var sizeClass
    @SceneStorage("section") private var section: AppSection = .spools

    var body: some View {
        if model.servers.isEmpty {
            NavigationStack {
                ServerFormView(existing: nil, isOnboarding: true) { server, secret in
                    try model.save(server, secret: secret)
                }
            }
        } else if let connection = model.connection {
            Group {
                if sizeClass == .regular {
                    SplitLayout()
                } else {
                    TabLayout(section: $section)
                }
            }
            .id(connection.server.id)
            .environment(connection)
        } else {
            NavigationStack { SettingsView() }
        }
    }
}

/// iPhone: Spools, Filaments, Vendors and Settings tabs, each with its own navigation stack.
struct TabLayout: View {
    @Binding var section: AppSection
    @Environment(AppModel.self) private var model
    @State private var spoolPath: [Int] = []

    var body: some View {
        TabView(selection: $section) {
            NavigationStack(path: $spoolPath) {
                SpoolsSection()
            }
            .connectionChrome()
            .tabItem { Label(AppSection.spools.title, systemImage: AppSection.spools.systemImage) }
            .tag(AppSection.spools)

            NavigationStack {
                CatalogFilamentListView()
            }
            .connectionChrome()
            .tabItem { Label(AppSection.filaments.title, systemImage: AppSection.filaments.systemImage) }
            .tag(AppSection.filaments)

            NavigationStack {
                CatalogVendorListView()
            }
            .connectionChrome()
            .tabItem { Label(AppSection.vendors.title, systemImage: AppSection.vendors.systemImage) }
            .tag(AppSection.vendors)

            NavigationStack {
                SettingsView()
            }
            .connectionChrome()
            .tabItem { Label(AppSection.settings.title, systemImage: AppSection.settings.systemImage) }
            .tag(AppSection.settings)
        }
        .widgetLinks(model: model) { spoolID in
            section = .spools
            if let spoolID { spoolPath = [spoolID] }
        }
    }
}

/// iPad: the spool list in the sidebar, the selected spool in the detail column, and Settings in
/// a sheet from the toolbar.
struct SplitLayout: View {
    @State private var showingSettings = false
    @State private var visibility = NavigationSplitViewVisibility.all
    @State private var section: AppSection = .spools
    @State private var selectedSpool: Int?
    @Environment(AppModel.self) private var model

    var body: some View {
        Group {
            if section == .filaments || section == .vendors {
                CatalogSplit(section: $section, visibility: $visibility) { showingSettings = true }
            } else {
                SpoolsSplit(visibility: $visibility, selection: $selectedSpool, section: $section) {
                    showingSettings = true
                }
            }
        }
            .connectionChrome()
            .sheet(isPresented: $showingSettings) {
                NavigationStack {
                    SettingsView()
                        .toolbar {
                            ToolbarItem(placement: .confirmationAction) {
                                Button("Done") { showingSettings = false }
                            }
                        }
                }
            }
            .widgetLinks(model: model) { spoolID in
                section = .spools
                if let spoolID { selectedSpool = spoolID }
            }
    }
}

extension View {
    /// Opens the spool (or the spool list) a widget linked to. `open(nil)` shows the list.
    func widgetLinks(model: AppModel, open: @escaping (Int?) -> Void) -> some View {
        modifier(WidgetLinkModifier(model: model, open: open))
    }
}

private struct WidgetLinkModifier: ViewModifier {
    let model: AppModel
    let open: (Int?) -> Void

    func body(content: Content) -> some View {
        content
            .onChange(of: model.pendingSpoolLink, initial: true) { _, link in
                guard let link else { return }
                open(link.spoolID)
                model.pendingSpoolLink = nil
            }
            .onChange(of: model.pendingSpoolList, initial: true) { _, list in
                guard list else { return }
                open(nil)
                model.pendingSpoolList = false
            }
    }
}

extension View {
    /// The connection banner on top and the notice toast at the bottom, over a whole navigation
    /// stack so pushed screens show them too.
    func connectionChrome() -> some View {
        modifier(ConnectionChrome())
    }
}

private struct ConnectionChrome: ViewModifier {
    @Environment(ServerConnection.self) private var connection
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        content
            .safeAreaInset(edge: .top, spacing: 0) { ConnectionBanner() }
            .overlay(alignment: .bottom) { NoticeToast() }
            .animation(reduceMotion ? nil : .default, value: connection.notice)
            .sensoryFeedback(trigger: connection.notice) { _, new in new == nil ? nil : .success }
            .sensoryFeedback(trigger: connection.banner) { _, new in new == nil ? nil : .error }
    }
}
