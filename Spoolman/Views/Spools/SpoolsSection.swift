// Spoolman for iOS. Copyright (c) 2026 Shikkie. Personal use and modification allowed;
// no redistribution of modified versions; revenue-generating use needs a license. See LICENSE.

import SwiftUI
import SpoolmanKit

/// iPhone: the spool list, pushing the detail.
struct SpoolsSection: View {
    var body: some View {
        SpoolListView()
    }
}

/// iPad: the spool list in the sidebar and the selected spool beside it.
struct SpoolsSplit: View {
    @Binding var visibility: NavigationSplitViewVisibility
    @Binding var selection: Int?
    @Binding var section: AppSection
    let showSettings: () -> Void
    @Environment(ServerConnection.self) private var connection

    private var selected: Int? { selection }

    var body: some View {
        NavigationSplitView(columnVisibility: $visibility) {
            SpoolListView(selection: $selection)
                .safeAreaInset(edge: .bottom) {
                    CatalogSidebarSwitcher(section: $section)
                }
                .navigationSplitViewColumnWidth(min: 320, ideal: 380)
                .toolbar {
                    ToolbarItem(placement: .topBarLeading) {
                        Button("Settings", systemImage: "gearshape", action: showSettings)
                            .keyboardShortcut(",", modifiers: .command)
                    }
                }
        } detail: {
            NavigationStack {
                if let selected, connection.spool(selected) != nil {
                    SpoolDetailView(spoolID: selected)
                        .id(selected)
                } else {
                    ContentUnavailableView("Select a spool", systemImage: "circle.circle")
                }
            }
        }
    }
}
