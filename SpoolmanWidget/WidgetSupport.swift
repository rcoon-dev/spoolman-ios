// Spoolman for iOS. Copyright (c) 2026 Shikkie. Personal use and modification allowed;
// no redistribution of modified versions; revenue-generating use needs a license. See LICENSE.

import AppIntents
import SwiftUI
import WidgetKit
import SpoolmanKit

/// What a widget timeline entry knows.
enum WidgetContent: Hashable {
    /// The App Group container is not available to this build (no App Group entitlement).
    case unavailable
    /// No snapshot yet: the app has not loaded spools since it was installed.
    case noSnapshot
    case snapshot(WidgetSnapshot)
}

struct SpoolEntry: TimelineEntry {
    let date: Date
    let content: WidgetContent
    /// The pinned spool, for the pinned-spool widget.
    var pinnedSpoolID: Int?
    /// The server the pinned spool was chosen on; nil when unknown.
    var pinnedServerID: String?
}

enum WidgetSnapshotReader {
    static func read() -> WidgetContent {
        guard let url = SharedContainer.snapshotURL() else { return .unavailable }
        guard let snapshot = WidgetSnapshotStore(url: url).read() else { return .noSnapshot }
        return .snapshot(snapshot)
    }

    /// Now, and when the snapshot turns stale, so the "old data" mark appears without the app.
    static func timeline<E: TimelineEntry>(entry: (Date) -> E, generatedAt: Date?) -> Timeline<E> {
        let now = Date()
        var entries = [entry(now)]
        if let generatedAt {
            let stale = generatedAt.addingTimeInterval(WidgetText.staleAfter)
            if stale > now { entries.append(entry(stale)) }
        }
        return Timeline(entries: entries, policy: .after(now.addingTimeInterval(60 * 60)))
    }
}

// MARK: Pinned spool configuration

/// A spool to pin, chosen from the snapshot's spools.
struct SpoolChoice: AppEntity {
    static let typeDisplayRepresentation = TypeDisplayRepresentation(name: "Spool")
    static let defaultQuery = SpoolChoiceQuery()

    /// "<server id>:<spool id>", so a choice from another server is not mistaken for this one.
    var id: String
    var spoolID: Int
    var title: String
    var subtitle: String

    var displayRepresentation: DisplayRepresentation {
        DisplayRepresentation(title: "\(title)", subtitle: "\(subtitle)")
    }

    init(spool: WidgetSpool, serverID: String) {
        id = "\(serverID):\(spool.id)"
        spoolID = spool.id
        title = spool.title + (spool.archived ? " (archived)" : "")
        subtitle = WidgetText.remaining(spool) + " · " + WidgetText.percent(spool)
    }
}

struct SpoolChoiceQuery: EntityQuery {
    private func choices() -> [SpoolChoice] {
        guard case .snapshot(let snapshot) = WidgetSnapshotReader.read() else { return [] }
        return snapshot.pickerSpools.map { SpoolChoice(spool: $0, serverID: snapshot.serverID) }
    }

    func entities(for identifiers: [String]) async throws -> [SpoolChoice] {
        let all = choices()
        return identifiers.compactMap { id in all.first { $0.id == id } }
    }

    func suggestedEntities() async throws -> [SpoolChoice] {
        choices()
    }
}

struct PinnedSpoolIntent: WidgetConfigurationIntent {
    static let title: LocalizedStringResource = "Pinned Spool"
    static let description = IntentDescription("Shows how much filament is left on one spool.")

    @Parameter(title: "Spool")
    var spool: SpoolChoice?
}

// MARK: Views

extension Color {
    /// The filament colour, or gray when unknown or invalid.
    init(filamentHex hex: String?) {
        guard let hex, let c = HexColor.components(hex) else {
            self = .gray
            return
        }
        self = Color(.sRGB, red: c.red, green: c.green, blue: c.blue, opacity: 1)
    }
}

/// A ring showing the remaining share.
struct RemainingRing: View {
    let spool: WidgetSpool
    var lineWidth: CGFloat = 6

    var body: some View {
        ZStack {
            Circle().stroke(Color.secondary.opacity(0.25), lineWidth: lineWidth)
            Circle()
                .trim(from: 0, to: spool.remainingFraction ?? 0)
                .stroke(Color(filamentHex: spool.colorHex), style: StrokeStyle(lineWidth: lineWidth, lineCap: .round))
                .rotationEffect(.degrees(-90))
            Text(WidgetText.percent(spool))
                .font(.system(.caption, design: .rounded).weight(.semibold))
                .minimumScaleFactor(0.6)
        }
    }
}

/// A short message, for setup and empty states.
struct WidgetMessage: View {
    let text: String

    var body: some View {
        Text(text)
            .font(.caption)
            .multilineTextAlignment(.center)
            .foregroundStyle(.secondary)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

enum WidgetMessages {
    static let unavailable = "Open Spoolman to set up widgets"
    static let noSnapshot = "Open Spoolman to load your spools"
    static let noSpools = "No spools yet"
    static let gone = "This spool is not on the selected server. Edit the widget to pick another."
}

/// "Updated 3 hr ago", with a clock icon when the snapshot is old.
struct UpdatedLabel: View {
    let generatedAt: Date
    let now: Date
    var short = false

    var body: some View {
        let stale = WidgetText.isStale(generatedAt: generatedAt, now: now)
        HStack(spacing: 2) {
            if stale { Image(systemName: "clock.badge.exclamationmark") }
            if short {
                Text(WidgetText.updatedShort(generatedAt: generatedAt, now: now))
            } else {
                Text(WidgetText.updated(generatedAt: generatedAt, now: now))
            }
        }
        .font(.caption2)
        .foregroundStyle(stale ? Color.orange : Color.secondary)
        .accessibilityLabel(WidgetText.updated(generatedAt: generatedAt, now: now) + (stale ? ", may be out of date" : ""))
    }
}

/// Widget background: the system background on the Home Screen, none on the Lock Screen.
struct SpoolWidgetBackground: ViewModifier {
    @Environment(\.widgetFamily) private var family

    func body(content: Content) -> some View {
        switch family {
        case .accessoryCircular, .accessoryRectangular, .accessoryInline:
            content.containerBackground(for: .widget) { Color.clear }
        default:
            content.containerBackground(for: .widget) { Color(.systemBackground) }
        }
    }
}

extension View {
    func spoolWidgetBackground() -> some View {
        modifier(SpoolWidgetBackground())
    }
}
