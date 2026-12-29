// Spoolman for iOS. Copyright (c) 2026 Shikkie. Personal use and modification allowed;
// no redistribution of modified versions; revenue-generating use needs a license. See LICENSE.

import SwiftUI
import SpoolmanKit

/// Undo for the most recent use or reweigh, and any error from undoing it.
struct UndoToast: View {
    @Environment(ServerConnection.self) private var connection

    var body: some View {
        let undo = connection.undoState
        if undo.pending != nil || undo.failure != nil {
            VStack(alignment: .leading, spacing: 8) {
                if let failure = undo.failure {
                    Label(failure, systemImage: "exclamationmark.triangle.fill")
                        .foregroundStyle(.red)
                        .fixedSize(horizontal: false, vertical: true)
                }
                HStack(spacing: 12) {
                    if let item = undo.pending {
                        Text(item.message)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .fixedSize(horizontal: false, vertical: true)
                        if undo.isUndoing {
                            ProgressView()
                                .accessibilityLabel("Undoing")
                        } else {
                            Button("Undo") {
                                Task { await connection.undoLastAction(item.id) }
                            }
                            .font(.subheadline.bold())
                            .frame(minHeight: 44)
                            .disabled(undo.isBusy)
                            .accessibilityLabel("Undo last change to spool #\(item.spoolID)")
                        }
                    } else {
                        Spacer(minLength: 0)
                    }
                    Button {
                        undo.controller.dismiss()
                    } label: {
                        Image(systemName: "xmark")
                            .frame(minWidth: 44, minHeight: 44)
                    }
                    .accessibilityLabel("Dismiss")
                    .disabled(undo.isUndoing)
                }
            }
            .font(.subheadline)
            .padding(.leading, 14)
            .padding(.trailing, 4)
            .padding(.vertical, undo.failure == nil ? 0 : 10)
            .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 16))
            .shadow(radius: 4)
            .padding(.horizontal, 12)
            .frame(maxWidth: 600)
        }
    }
}
