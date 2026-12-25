// Spoolman for iOS. Copyright (c) 2026 Shikkie. Personal use and modification allowed;
// no redistribution of modified versions; revenue-generating use needs a license. See LICENSE.

import SwiftUI
import SpoolmanKit

/// The connection's success line, shown briefly at the bottom and read by VoiceOver.
struct NoticeToast: View {
    @Environment(ServerConnection.self) private var connection

    var body: some View {
        if let notice = connection.notice {
            Label(notice, systemImage: "checkmark.circle.fill")
                .font(.subheadline)
                .padding(.horizontal, 14)
                .padding(.vertical, 10)
                .background(.regularMaterial, in: Capsule())
                .shadow(radius: 4)
                .padding(.bottom, 12)
                .onTapGesture { connection.clearNotice() }
                .transition(.move(edge: .bottom).combined(with: .opacity))
                .accessibilityAddTraits(.isStaticText)
                .onAppear { UIAccessibility.post(notification: .announcement, argument: notice) }
        }
    }
}
