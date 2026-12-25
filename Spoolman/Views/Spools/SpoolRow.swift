// Spoolman for iOS. Copyright (c) 2026 Shikkie. Personal use and modification allowed;
// no redistribution of modified versions; revenue-generating use needs a license. See LICENSE.

import SwiftUI
import SpoolmanKit

/// One spool in the list: colour, filament, material, location, and what is left.
struct SpoolRow: View {
    let spool: Spool

    var body: some View {
        HStack(alignment: .center, spacing: 12) {
            FilamentSwatch(filament: spool.filament, size: 32)
            VStack(alignment: .leading, spacing: 4) {
                HStack(alignment: .firstTextBaseline) {
                    Text(spool.filament.displayName)
                        .font(.headline)
                        .lineLimit(2)
                    Spacer(minLength: 4)
                    Text("#\(spool.id)")
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(.secondary)
                }
                HStack(spacing: 6) {
                    Text(spool.filament.materialSummary)
                    if let location = spool.location, !location.isEmpty {
                        Label(location, systemImage: "mappin.and.ellipse").labelStyle(.titleAndIcon)
                    }
                    if spool.archived {
                        Label("Archived", systemImage: "archivebox").foregroundStyle(.orange)
                    }
                }
                .font(.caption)
                .foregroundStyle(.secondary)
                .lineLimit(1)
                if spool.remainingFraction != nil {
                    RemainingBar(spool: spool)
                }
                Text(remainingText)
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
            }
        }
        .padding(.vertical, 2)
        .opacity(spool.archived ? 0.7 : 1)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(accessibilityText)
    }

    private var remainingText: String {
        guard let remaining = spool.remainingWeight else {
            return "Used \(SpoolmanFormat.weight(spool.usedWeight))"
        }
        var text = "\(SpoolmanFormat.weight(remaining)) left"
        if let initial = spool.effectiveInitialWeight, initial > 0 {
            text += " · \(SpoolmanFormat.percent(remaining: remaining, initial: initial))%"
        }
        if let length = spool.remainingLength {
            text += " · \(SpoolmanFormat.length(length))"
        }
        return text
    }

    private var accessibilityText: String {
        var parts = ["Spool \(spool.id)", spool.filament.displayName, spool.filament.materialSummary]
        if let location = spool.location, !location.isEmpty { parts.append("at \(location)") }
        if spool.archived { parts.append("archived") }
        parts.append(remainingText)
        return parts.joined(separator: ", ")
    }
}
