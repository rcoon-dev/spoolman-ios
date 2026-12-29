// Spoolman for iOS. Copyright (c) 2026 Shikkie. Personal use and modification allowed;
// no redistribution of modified versions; revenue-generating use needs a license. See LICENSE.

import SwiftUI
import SpoolmanKit

/// The connection's success line, shown briefly at the bottom and read by VoiceOver.
/// After a use or a reweigh it is the undo toast, which stays a little longer.
struct NoticeToast: View {
    @Environment(ServerConnection.self) private var connection

    var body: some View {
        VStack(spacing: 8) {
            if let notice = connection.notice, !showsUndo {
                Label(notice, systemImage: "checkmark.circle.fill")
                    .font(.subheadline)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 10)
                    .background(.regularMaterial, in: Capsule())
                    .shadow(radius: 4)
                    .onTapGesture { connection.clearNotice() }
                    .transition(.move(edge: .bottom).combined(with: .opacity))
                    .accessibilityAddTraits(.isStaticText)
            }
            UndoToast()
        }
        .padding(.bottom, 12)
        .onChange(of: connection.notice) { _, notice in
            if let notice {
                UIAccessibility.post(notification: .announcement, argument: notice)
            }
        }
        .onChange(of: connection.undoState.failure) { _, failure in
            if let failure {
                UIAccessibility.post(notification: .announcement, argument: failure)
            }
        }
    }

    private var showsUndo: Bool {
        guard let item = connection.undoState.pending else { return false }
        return connection.notice == item.message
    }
}
