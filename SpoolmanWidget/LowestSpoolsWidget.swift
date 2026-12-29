// Spoolman for iOS. Copyright (c) 2026 Shikkie. Personal use and modification allowed;
// no redistribution of modified versions; revenue-generating use needs a license. See LICENSE.

import SwiftUI
import WidgetKit
import SpoolmanKit

struct LowestSpoolsProvider: TimelineProvider {
    func placeholder(in context: Context) -> SpoolEntry {
        SpoolEntry(date: Date(), content: .snapshot(.preview))
    }

    func getSnapshot(in context: Context, completion: @escaping (SpoolEntry) -> Void) {
        let content = WidgetSnapshotReader.read()
        if context.isPreview, case .snapshot = content {
            completion(SpoolEntry(date: Date(), content: content))
        } else if context.isPreview {
            completion(placeholder(in: context))
        } else {
            completion(SpoolEntry(date: Date(), content: content))
        }
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<SpoolEntry>) -> Void) {
        let content = WidgetSnapshotReader.read()
        var generatedAt: Date?
        if case .snapshot(let snapshot) = content { generatedAt = snapshot.generatedAt }
        completion(WidgetSnapshotReader.timeline(entry: { SpoolEntry(date: $0, content: content) },
                                                 generatedAt: generatedAt))
    }
}

struct LowestSpoolsWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "SpoolmanLowestSpools", provider: LowestSpoolsProvider()) { entry in
            LowestSpoolsView(entry: entry)
        }
        .configurationDisplayName("Lowest Spools")
        .description("The spools with the least filament left.")
        .supportedFamilies([.systemSmall, .systemMedium,
                            .accessoryCircular, .accessoryRectangular, .accessoryInline])
    }
}

struct LowestSpoolsView: View {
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

    private var lowest: [WidgetSpool] {
        snapshot?.lowestSpools(limit: family == .systemMedium ? 4 : 3) ?? []
    }

    private var link: URL? {
        guard let snapshot else { return SpoolDeepLink.listURL }
        if family == .systemMedium || family == .accessoryRectangular || lowest.isEmpty {
            return SpoolDeepLink.listURL
        }
        return SpoolDeepLink.url(spoolID: lowest[0].id, serverID: snapshot.serverID)
    }

    private var message: String? {
        switch entry.content {
        case .unavailable: return WidgetMessages.unavailable
        case .noSnapshot: return WidgetMessages.noSnapshot
        case .snapshot:
            return lowest.isEmpty ? WidgetMessages.noSpools : nil
        }
    }

    @ViewBuilder private var content: some View {
        if let message {
            if family == .accessoryInline {
                Text(message)
            } else {
                WidgetMessage(text: message)
            }
        } else if let snapshot, let first = lowest.first {
            switch family {
            case .accessoryCircular:
                Gauge(value: first.remainingFraction ?? 0) {
                    Text("#\(first.id)")
                } currentValueLabel: {
                    Text(WidgetText.percent(first))
                }
                .gaugeStyle(.accessoryCircularCapacity)
            case .accessoryRectangular:
                VStack(alignment: .leading, spacing: 1) {
                    ForEach(lowest.prefix(2)) { spool in
                        Text("#\(spool.id) \(spool.name) \(WidgetText.percent(spool))")
                            .font(.caption).lineLimit(1)
                    }
                    UpdatedLabel(generatedAt: snapshot.generatedAt, now: entry.date, short: true)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            case .accessoryInline:
                Text("Low: #\(first.id) \(first.name) \(WidgetText.percent(first))")
            default:
                VStack(alignment: .leading, spacing: 5) {
                    Text("Lowest spools").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                    ForEach(lowest) { spool in
                        Link(destination: SpoolDeepLink.url(spoolID: spool.id, serverID: snapshot.serverID)) {
                            LowestRow(spool: spool, showName: family == .systemMedium)
                        }
                    }
                    Spacer(minLength: 0)
                    UpdatedLabel(generatedAt: snapshot.generatedAt, now: entry.date, short: family != .systemMedium)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }
}

private struct LowestRow: View {
    let spool: WidgetSpool
    let showName: Bool

    var body: some View {
        HStack(spacing: 6) {
            Circle()
                .fill(Color(filamentHex: spool.colorHex))
                .frame(width: 9, height: 9)
            Text("#\(spool.id)").font(.caption.monospacedDigit()).foregroundStyle(.secondary)
            Text(spool.name).font(.caption).lineLimit(1)
            Spacer(minLength: 4)
            if showName {
                Text(WidgetText.remaining(spool)).font(.caption.monospacedDigit()).foregroundStyle(.secondary)
            }
            Text(WidgetText.percent(spool)).font(.caption.monospacedDigit().weight(.semibold))
        }
    }
}
