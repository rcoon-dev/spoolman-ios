// Spoolman for iOS. Copyright (c) 2026 Shikkie. Personal use and modification allowed;
// no redistribution of modified versions; revenue-generating use needs a license. See LICENSE.

import SwiftUI
import SpoolmanKit

/// Confirmation for deleting a filament or vendor. Details and lists share it.
struct CatalogDeletionDialog: ViewModifier {
    @Environment(ServerConnection.self) private var connection
    let model: CatalogDetailObserver?
    var showsErrors = false
    var onDeleted: (CatalogItem) -> Void = { _ in }

    private var title: String {
        model?.confirmationTitle ?? "Delete?"
    }

    private var presented: Binding<Bool> {
        Binding(
            get: { model?.confirmation != nil },
            set: { shown in
                if !shown { model?.confirmation = nil }
            })
    }

    private var errorPresented: Binding<Bool> {
        Binding(
            get: { showsErrors && model?.error != nil },
            set: { shown in
                if !shown && showsErrors { model?.dismissError() }
            })
    }

    func body(content: Content) -> some View {
        content
            .confirmationDialog(title, isPresented: presented, titleVisibility: .visible,
                                presenting: model?.confirmation) { usage in
                Button("Delete \(usage.item.title)", role: .destructive) {
                    guard let model else { return }
                    Task {
                        if await model.confirmDelete(client: connection.client, confirmed: usage) {
                            connection.catalogDeleted(model.item)
                            connection.announce("Deleted \(model.item.noun) \(model.name).")
                            onDeleted(model.item)
                        }
                    }
                }
                Button("Cancel", role: .cancel) {}
            } message: { usage in
                Text(usage.confirmationMessage)
            }
            .alert("Can't delete this item", isPresented: errorPresented) {
                Button("OK", role: .cancel) {}
            } message: {
                Text(model?.error ?? "")
            }
    }
}
