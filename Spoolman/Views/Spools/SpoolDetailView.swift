// Spoolman for iOS. Copyright (c) 2026 Shikkie. Personal use and modification allowed;
// no redistribution of modified versions; revenue-generating use needs a license. See LICENSE.

import SwiftUI
import SpoolmanKit

/// One spool: what is left, its filament, where it is, and the actions (use, reweigh, edit,
/// archive, delete). Reloads the spool from the server on open and on pull to refresh.
struct SpoolDetailView: View {
    let spoolID: Int
    @Environment(ServerConnection.self) private var connection
    @State private var sheet: DetailSheet?
    @State private var missing = false
    @State private var confirmingDelete = false
    @Environment(\.dismiss) private var dismiss
    @Environment(\.dynamicTypeSize) private var typeSize

    enum DetailSheet: Identifiable {
        case use, reweigh, edit
        case extra(ExtraTarget)
        var id: String {
            switch self {
            case .use: return "use"
            case .reweigh: return "reweigh"
            case .edit: return "edit"
            case .extra(let target): return "extra-\(target)"
            }
        }
    }

    var body: some View {
        Group {
            if let spool = connection.spool(spoolID) {
                content(spool)
            } else if missing || connection.spoolsLoaded {
                // Gone from the loaded list too, for example deleted on another device and
                // reported over the websocket.
                ContentUnavailableView("Spool not found", systemImage: "questionmark.circle",
                                       description: Text("Spool #\(spoolID) is no longer on \(connection.server.name)."))
            } else {
                ProgressView()
            }
        }
        .task { await reload() }
        .refreshable { await reload() }
        .confirmationDialog(
            "Delete spool #\(spoolID)?", isPresented: $confirmingDelete, titleVisibility: .visible
        ) {
            Button("Delete Spool", role: .destructive) {
                guard let spool = connection.spool(spoolID) else { return }
                Task { if await connection.delete(spool) { dismiss() } }
            }
        } message: {
            Text("This removes it from \(connection.server.name) and can't be undone. Archive it instead to keep its history.")
        }
        .sheet(item: $sheet) { which in
            if let spool = connection.spool(spoolID) {
                NavigationStack {
                    switch which {
                    case .use: UseSpoolView(spool: spool)
                    case .reweigh: ReweighView(spool: spool)
                    case .edit: EditSpoolView(spool: spool)
                    case .extra(let target): EditExtraFieldsView(target: target)
                    }
                }
            }
        }
    }

    private func reload() async {
        do {
            let fresh = try await connection.client.spool(spoolID)
            connection.upsert(fresh)
            missing = false
        } catch {
            let mapped = SpoolmanError.from(transport: error)
            if case .notFound = mapped {
                connection.removeSpool(spoolID)
                missing = true
            } else if mapped != .cancelled {
                connection.report(mapped)
            }
        }
    }

    @ViewBuilder
    private func content(_ spool: Spool) -> some View {
        List {
            Section {
                SpoolHeader(spool: spool)
                actionButtons(spool)
            }
            weightSection(spool)
            filamentSection(spool.filament)
            spoolSection(spool)
            extraSection(spool)
        }
        .navigationTitle("Spool #\(spool.id)")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Button("Edit") { sheet = .edit }
                    .keyboardShortcut("e", modifiers: .command)
            }
            ToolbarItem(placement: .secondaryAction) {
                Menu("More", systemImage: "ellipsis.circle") {
                    Button(spool.archived ? "Restore from Archive" : "Archive",
                           systemImage: spool.archived ? "tray.and.arrow.up" : "archivebox") {
                        Task { await connection.setArchived(spool, !spool.archived) }
                    }
                    Button("Delete Spool…", systemImage: "trash", role: .destructive) {
                        confirmingDelete = true
                    }
                }
            }
        }
    }

    private func actionButtons(_ spool: Spool) -> some View {
        let layout = typeSize.isAccessibilitySize ? AnyLayout(VStackLayout(spacing: 12)) : AnyLayout(HStackLayout(spacing: 12))
        return layout {
            Button {
                sheet = .use
            } label: {
                Label("Use filament", systemImage: "minus.circle").frame(maxWidth: .infinity)
            }
            .keyboardShortcut("u", modifiers: .command)
            Button {
                sheet = .reweigh
            } label: {
                Label("Reweigh", systemImage: "scalemass").frame(maxWidth: .infinity)
            }
            .keyboardShortcut("w", modifiers: [.command, .shift])
        }
        .buttonStyle(.bordered)
        .controlSize(.large)
        .disabled(spool.archived)
    }

    private func weightSection(_ spool: Spool) -> some View {
        Section("Weight") {
            if let remaining = spool.remainingWeight {
                LabeledContent("Remaining", value: SpoolmanFormat.weight(remaining))
            }
            LabeledContent("Used", value: SpoolmanFormat.weight(spool.usedWeight))
            if let initial = spool.effectiveInitialWeight {
                LabeledContent("Initial (net)", value: SpoolmanFormat.weight(initial))
            } else {
                LabeledContent("Initial (net)", value: "Not set")
            }
            if let tare = spool.effectiveSpoolWeight {
                LabeledContent("Empty spool", value: SpoolmanFormat.weight(tare))
            }
            if let gross = spool.expectedGrossWeight {
                LabeledContent("Scale should read", value: SpoolmanFormat.gramsWithUnit(gross))
            }
            if let length = spool.remainingLength {
                LabeledContent("Length left", value: SpoolmanFormat.length(length))
            }
            LabeledContent("Length used", value: SpoolmanFormat.length(spool.usedLength))
        }
    }

    private func filamentSection(_ filament: Filament) -> some View {
        Section("Filament") {
            LabeledContent("Name", value: filament.name ?? "—")
            if let vendor = filament.vendor { LabeledContent("Vendor", value: vendor.name) }
            if let material = filament.material { LabeledContent("Material", value: material) }
            LabeledContent("Diameter", value: SpoolmanFormat.diameter(filament.diameter))
            LabeledContent("Density", value: SpoolmanFormat.density(filament.density))
            if let weight = filament.weight { LabeledContent("Net weight", value: SpoolmanFormat.weight(weight)) }
            if !filament.colors.isEmpty {
                LabeledContent("Colour") {
                    HStack {
                        FilamentSwatch(filament: filament, size: 18)
                        Text(filament.colors.map { "#" + $0 }.joined(separator: ", "))
                            .font(.callout.monospaced())
                    }
                }
            }
            if let temp = filament.settingsExtruderTemp {
                LabeledContent("Nozzle", value: SpoolmanFormat.temperature(temp))
            }
            if let temp = filament.settingsBedTemp {
                LabeledContent("Bed", value: SpoolmanFormat.temperature(temp))
            }
            if let article = filament.articleNumber, !article.isEmpty {
                LabeledContent("Article number", value: article)
            }
            if let price = filament.price { LabeledContent("Filament price", value: connection.price(price)) }
            FilamentPricePerKilogramRow(filament: filament)
            if let comment = filament.comment, !comment.isEmpty {
                Text(comment).font(.callout).foregroundStyle(.secondary)
            }
        }
    }

    private func spoolSection(_ spool: Spool) -> some View {
        Section("Spool") {
            if spool.archived {
                Label("Archived", systemImage: "archivebox").foregroundStyle(.orange)
                Button("Restore from Archive", systemImage: "tray.and.arrow.up") {
                    Task { await connection.setArchived(spool, false) }
                }
            }
            LabeledContent("Location", value: spool.location.flatMap { $0.isEmpty ? nil : $0 } ?? "—")
            if let lot = spool.lotNumber, !lot.isEmpty { LabeledContent("Lot", value: lot) }
            if let price = spool.price { LabeledContent("Price", value: connection.price(price)) }
            RemainingValueRow(spool: spool)
            LabeledContent("Registered", value: spool.registered.formatted(date: .abbreviated, time: .shortened))
            if let first = spool.firstUsed {
                LabeledContent("First used", value: first.formatted(date: .abbreviated, time: .shortened))
            }
            if let last = spool.lastUsed {
                LabeledContent("Last used", value: last.formatted(.relative(presentation: .named)))
            }
            if let comment = spool.comment, !comment.isEmpty {
                Text(comment).font(.callout)
            }
        }
    }

    /// The spool's extra values, then the filament's and its vendor's, each with a way to edit
    /// the filament's and vendor's (the spool's are edited with Edit).
    @ViewBuilder
    private func extraSection(_ spool: Spool) -> some View {
        let rows = ExtraValue.rows(extra: spool.extra, fields: connection.spoolFields)
        if !rows.isEmpty {
            Section {
                ExtraValuesRows(rows: rows)
            } header: {
                Text("Extra fields")
            }
        }
        relatedExtraSection("Filament extra fields", extra: spool.filament.extra,
                            fields: connection.filamentFields, target: .filament(spool.filament.id))
        if let vendor = spool.filament.vendor {
            relatedExtraSection("Vendor extra fields", extra: vendor.extra,
                                fields: connection.vendorFields, target: .vendor(vendor.id))
        }
    }

    @ViewBuilder
    private func relatedExtraSection(_ title: String, extra: [String: String], fields: [ExtraField],
                                     target: ExtraTarget) -> some View {
        let rows = ExtraValue.rows(extra: extra, fields: fields)
        if !rows.isEmpty || !fields.isEmpty {
            Section(title) {
                ExtraValuesRows(rows: rows)
                Button(rows.isEmpty ? "Set Extra Fields" : "Edit Extra Fields") {
                    sheet = .extra(target)
                }
            }
        }
    }
}

/// The top of the detail: colour, filament, and the big remaining number with its bar.
struct SpoolHeader: View {
    let spool: Spool

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 14) {
                FilamentSwatch(filament: spool.filament, size: 48)
                VStack(alignment: .leading, spacing: 2) {
                    Text(spool.filament.displayName).font(.title3.bold())
                        .accessibilityAddTraits(.isHeader)
                    Text(spool.filament.materialSummary).foregroundStyle(.secondary)
                }
            }
            if let remaining = spool.remainingWeight {
                HStack(alignment: .firstTextBaseline) {
                    Text(SpoolmanFormat.weight(remaining))
                        .font(.largeTitle.bold().monospacedDigit())
                    Text("left").foregroundStyle(.secondary)
                    Spacer()
                    if let initial = spool.effectiveInitialWeight, initial > 0 {
                        Text("\(SpoolmanFormat.percent(remaining: remaining, initial: initial))%")
                            .font(.title3.monospacedDigit())
                            .foregroundStyle(.secondary)
                    }
                }
                RemainingBar(spool: spool)
            } else {
                Text("Used \(SpoolmanFormat.weight(spool.usedWeight)). Set the initial weight to track what is left.")
                    .foregroundStyle(.secondary)
            }
        }
        .padding(.vertical, 4)
        .accessibilityElement(children: .combine)
    }
}
