// Spoolman for iOS. Copyright (c) 2026 Shikkie. Personal use and modification allowed;
// no redistribution of modified versions; revenue-generating use needs a license. See LICENSE.

import SwiftUI
import SpoolmanKit

/// The connection's error banner: offline, a proxy asking for credentials, or a failed action.
struct ConnectionBanner: View {
    @Environment(ServerConnection.self) private var connection

    var body: some View {
        if let error = connection.banner {
            ErrorBanner(error: error, retry: error.isConnectionProblem ? {
                Task { await connection.refreshAll() }
            } : nil, dismiss: { connection.banner = nil })
        }
    }
}

struct ErrorBanner: View {
    let error: SpoolmanError
    var retry: (() -> Void)?
    var dismiss: (() -> Void)?

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: icon)
                .foregroundStyle(.orange)
                .accessibilityHidden(true)
            Text(error.userMessage)
                .font(.subheadline)
                .frame(maxWidth: .infinity, alignment: .leading)
            if let retry {
                Button("Retry", action: retry).font(.subheadline.bold())
            }
            if let dismiss {
                Button {
                    dismiss()
                } label: {
                    Image(systemName: "xmark")
                }
                .accessibilityLabel("Dismiss")
            }
        }
        .padding(12)
        .background(.thinMaterial)
        .accessibilityElement(children: .contain)
    }

    private var icon: String {
        switch error {
        case .needsCredentials: return "key.slash"
        case .unreachable: return "wifi.exclamationmark"
        default: return "exclamationmark.triangle.fill"
        }
    }
}
