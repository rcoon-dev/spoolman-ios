// Spoolman for iOS. Copyright (c) 2026 Shikkie. Personal use and modification allowed;
// no redistribution of modified versions; revenue-generating use needs a license. See LICENSE.

import SwiftUI
import SpoolmanKit

/// iPad sidebar switcher between spools, filaments and vendors.
struct CatalogSidebarSwitcher: View {
    @Binding var section: AppSection
    private let sections: [AppSection] = [.spools, .filaments, .vendors]

    var body: some View {
        HStack(spacing: 4) {
            ForEach(sections) { item in
                Button {
                    section = item
                } label: {
                    VStack(spacing: 2) {
                        Image(systemName: item.systemImage)
                        Text(item.title).font(.caption)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 6)
                }
                .foregroundStyle(section == item ? Color.accentColor : Color.secondary)
                .accessibilityAddTraits(section == item ? .isSelected : [])
            }
        }
        .buttonStyle(.plain)
        .background(.bar)
    }
}

/// iPad: the filament or vendor list in the sidebar, the selected item beside it.
struct CatalogSplit: View {
    @Binding var section: AppSection
    @Binding var visibility: NavigationSplitViewVisibility
    let showSettings: () -> Void
    @State private var filamentSelection: CatalogItem?
    @State private var vendorSelection: CatalogItem?

    private var selected: CatalogItem? {
        section == .vendors ? vendorSelection : filamentSelection
    }

    var body: some View {
        NavigationSplitView(columnVisibility: $visibility) {
            Group {
                if section == .vendors {
                    CatalogVendorListView(selection: $vendorSelection)
                } else {
                    CatalogFilamentListView(selection: $filamentSelection)
                }
            }
            .navigationSplitViewColumnWidth(min: 320, ideal: 380)
            .safeAreaInset(edge: .bottom) {
                CatalogSidebarSwitcher(section: $section)
            }
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("Settings", systemImage: "gearshape", action: showSettings)
                        .keyboardShortcut(",", modifiers: .command)
                }
            }
        } detail: {
            NavigationStack {
                if let selected {
                    CatalogDetailView(item: selected) {
                        if section == .vendors {
                            vendorSelection = nil
                        } else {
                            filamentSelection = nil
                        }
                    }
                    .id(selected)
                    .navigationDestination(for: CatalogItem.self) { item in
                        CatalogDetailView(item: item)
                    }
                } else {
                    ContentUnavailableView(section == .vendors ? "Select a vendor" : "Select a filament",
                                           systemImage: section.systemImage)
                }
            }
        }
    }
}
