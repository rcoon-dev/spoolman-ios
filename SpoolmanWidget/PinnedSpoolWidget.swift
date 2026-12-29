// Spoolman for iOS. Copyright (c) 2026 Shikkie. Personal use and modification allowed;
// no redistribution of modified versions; revenue-generating use needs a license. See LICENSE.

import AppIntents
import SwiftUI
import WidgetKit
import SpoolmanKit

struct PinnedSpoolProvider: AppIntentTimelineProvider {
    func placeholder(in context: Context) -> SpoolEntry {
        SpoolEntry(date: Date(), content: .snapshot(.preview), pinnedSpoolID: 3, pinnedServerID: "preview")
    }

    func snapshot(for configuration: PinnedSpoolIntent, in context: Context) async -> SpoolEntry {
        let entry = makeEntry(configuration, date: Date())
        if context.isPreview, case .snapshot = entry.content { return entry }
        if context.isPreview { return placeholder(in: context) }
        return entry
    }

    func timeline(for configuration: PinnedSpoolIntent, in context: Context) async -> Timeline<SpoolEntry> {
        let entry = makeEntry(configuration, date: Date())
        var generatedAt: Date?
        if case .snapshot(let snapshot) = entry.content { generatedAt = snapshot.generatedAt }
        return WidgetSnapshotReader.timeline(entry: { date in
            var copy = entry
            copy.date = date
            return copy
        }, generatedAt: generatedAt)
    }

    private func makeEntry(_ configuration: PinnedSpoolIntent, date: Date) -> SpoolEntry {
        let choice = configuration.spool
        let server = choice?.id.split(separator: ":").first.map(String.init)
        return SpoolEntry(date: date, content: WidgetSnapshotReader.read(), pinnedSpoolID: choice?.spoolID,
                          pinnedServerID: server)
    }
}

struct PinnedSpoolWidget: Widget {
    var body: some WidgetConfiguration {
        AppIntentConfiguration(kind: "SpoolmanPinnedSpool", intent: PinnedSpoolIntent.self,
                               provider: PinnedSpoolProvider()) { entry in
            PinnedSpoolView(entry: entry)
        }
        .configurationDisplayName("Pinned Spool")
        .description("How much filament is left on one spool.")
        .supportedFamilies([.systemSmall, .systemMedium,
                            .accessoryCircular, .accessoryRectangular, .accessoryInline])
    }
}

struct PinnedSpoolView: View {
    let entry: SpoolEntry
    @Environment(\.widgetFamily) private var family

    var body: some View {
        content
            .spoolWidgetBackground()
            .widgetURL(link)
    }

    private var snapshot: WidgetSnapshot? {
        if case .snapshot(let snapshot) = entry.content { return snapshot }
        return nil
    }

    /// The chosen spool, or the lowest one when nothing is chosen yet.
    private var spool: WidgetSpool? {
        guard let snapshot else { return nil }
        if let id = entry.pinnedSpoolID {
            // A spool chosen on another server is not the same spool here.
            if let server = entry.pinnedServerID, server != snapshot.serverID { return nil }
            return snapshot.spool(id)
        }
        return snapshot.lowestSpools(limit: 1).first ?? snapshot.pickerSpools.first
    }

    private var link: URL? {
        guard let snapshot, let spool else { return SpoolDeepLink.listURL }
        return SpoolDeepLink.url(spoolID: spool.id, serverID: snapshot.serverID)
    }

    private var message: String? {
        switch entry.content {
        case .unavailable: return WidgetMessages.unavailable
        case .noSnapshot: return WidgetMessages.noSnapshot
        case .snapshot(let snapshot):
            if snapshot.spools.isEmpty { return WidgetMessages.noSpools }
            if spool == nil { return WidgetMessages.gone }
            return nil
        }
    }

    @ViewBuilder private var content: some View {
        if let message {
            if family == .accessoryInline {
                Text(message)
            } else {
                WidgetMessage(text: message)
            }
        } else if let spool, let snapshot {
            switch family {
            case .accessoryCircular:
                Gauge(value: spool.remainingFraction ?? 0) {
                    Text("#\(spool.id)")
                } currentValueLabel: {
                    Text(WidgetText.percent(spool))
                }
                .gaugeStyle(.accessoryCircularCapacity)
            case .accessoryRectangular:
                VStack(alignment: .leading, spacing: 1) {
                    Text(spool.title).font(.headline).lineLimit(1)
                    Text(WidgetText.remaining(spool) + " · " + WidgetText.percent(spool)).font(.body)
                    UpdatedLabel(generatedAt: snapshot.generatedAt, now: entry.date, short: true)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            case .accessoryInline:
                Text("#\(spool.id) \(spool.name) \(WidgetText.percent(spool))")
            case .systemMedium:
                HStack(spacing: 16) {
                    RemainingRing(spool: spool, lineWidth: 9).frame(width: 84, height: 84)
                    VStack(alignment: .leading, spacing: 4) {
                        Text(spool.title).font(.headline).lineLimit(2)
                        if let material = spool.material, !material.isEmpty {
                            Text(material).font(.caption).foregroundStyle(.secondary)
                        }
                        Text(WidgetText.remaining(spool) + " left").font(.title3.weight(.semibold))
                        if let length = WidgetText.length(spool) {
                            Text(length).font(.caption).foregroundStyle(.secondary)
                        }
                        if spool.archived { Text("Archived").font(.caption2).foregroundStyle(.secondary) }
                        Spacer(minLength: 0)
                        UpdatedLabel(generatedAt: snapshot.generatedAt, now: entry.date)
                    }
                    Spacer(minLength: 0)
                }
            default:
                VStack(alignment: .leading, spacing: 6) {
                    HStack(alignment: .top) {
                        RemainingRing(spool: spool).frame(width: 52, height: 52)
                        Spacer(minLength: 0)
                        if spool.archived { Image(systemName: "archivebox").font(.caption).foregroundStyle(.secondary) }
                    }
                    Text(spool.title).font(.caption.weight(.semibold)).lineLimit(2)
                    Text(WidgetText.remaining(spool) + " left").font(.subheadline)
                    Spacer(minLength: 0)
                    UpdatedLabel(generatedAt: snapshot.generatedAt, now: entry.date, short: true)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }
}
