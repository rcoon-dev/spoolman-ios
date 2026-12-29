// Spoolman for iOS. Copyright (c) 2026 Shikkie. Personal use and modification allowed;
// no redistribution of modified versions; revenue-generating use needs a license. See LICENSE.

import SwiftUI
import SpoolmanKit

/// Settings: the saved Spoolman servers (pick, add, edit, reorder, forget), the connected
/// server's details, and About.
struct SettingsView: View {
    @Environment(AppModel.self) private var model
    @State private var adding = false
    @State private var editing: SavedServer?
    @State private var forgetting: SavedServer?

    var body: some View {
        List {
            if let error = model.loadError {
                Section {
                    Label(error, systemImage: "exclamationmark.triangle").foregroundStyle(.orange)
                }
            }
            Section {
                ForEach(model.servers) { server in
                    Button {
                        model.select(server.id)
                    } label: {
                        ServerRow(server: server, isSelected: server.id == model.selectedServerID,
                                  hasSecret: model.hasSecret(server))
                    }
                    .foregroundStyle(.primary)
                    .swipeActions {
                        Button("Forget", role: .destructive) { forgetting = server }
                        Button("Edit") { editing = server }.tint(.blue)
                    }
                    .contextMenu {
                        Button("Edit", systemImage: "pencil") { editing = server }
                        Button("Forget", systemImage: "trash", role: .destructive) { forgetting = server }
                    }
                }
                .onMove { model.move(fromOffsets: $0, toOffset: $1) }
                Button("Add Server", systemImage: "plus") { adding = true }
            } header: {
                Text("Spoolman servers")
            } footer: {
                Text("Tap a server to switch to it. Only the selected server is loaded.")
            }
            if let connection = model.connection {
                ConnectedServerSection(connection: connection)
            }
            WidgetsSection()
            Section("About") {
                LabeledContent("App", value: AppVersion.about)
                LabeledContent("Tested with", value: "Spoolman \(SpoolmanKit.testedServerVersion)")
                Text("An independent client for Spoolman (github.com/Donkie/Spoolman). Source-available, personal use. See LICENSE in the repository.")
                    .font(.footnote).foregroundStyle(.secondary)
            }
        }
        .navigationTitle("Settings")
        .toolbar { EditButton() }
        .sheet(isPresented: $adding) {
            NavigationStack {
                ServerFormView(existing: nil) { server, secret in try model.save(server, secret: secret) }
            }
        }
        .sheet(item: $editing) { server in
            NavigationStack {
                ServerFormView(existing: server, hasStoredSecret: model.hasSecret(server),
                               storedSecretClient: { address, auth in
                                   model.clientWithStoredSecret(for: server, address: address, auth: auth)
                               }) { updated, secret in
                    try model.save(updated, secret: secret)
                }
            }
        }
        .confirmationDialog(
            "Forget \(forgetting?.name ?? "this server")?",
            isPresented: Binding(get: { forgetting != nil }, set: { if !$0 { forgetting = nil } }),
            titleVisibility: .visible,
            presenting: forgetting
        ) { server in
            Button("Forget", role: .destructive) { model.forget(server.id) }
        } message: { _ in
            Text("Removes it and its proxy password from this device. Your spools on the server are not changed.")
        }
    }
}

/// The installed app's version, from the bundle, not the Kit's own constant.
enum AppVersion {
    /// `1.1 (2)` from `CFBundleShortVersionString` and `CFBundleVersion`.
    static var about: String {
        let info = Bundle.main.infoDictionary
        let version = info?["CFBundleShortVersionString"] as? String ?? ""
        let build = info?["CFBundleVersion"] as? String ?? ""
        let name = "Spoolman for iOS"
        if version.isEmpty { return name }
        if build.isEmpty || build == version { return "\(name) \(version)" }
        return "\(name) \(version) (\(build))"
    }
}

/// What the connected Spoolman says about itself (`/api/v1/info`).
struct ConnectedServerSection: View {
    let connection: ServerConnection

    var body: some View {
        Section {
            if let info = connection.info {
                LabeledContent("Version", value: info.version)
                if info.updateAvailable, let latest = info.latestVersion {
                    LabeledContent("Update available", value: latest)
                }
                LabeledContent("Database", value: info.databaseName)
                LabeledContent("Automatic backups", value: info.automaticBackups ? "On" : "Off")
                LabeledContent("Currency", value: connection.money.settingsDescription)
                LabeledContent("Spools", value: "\(connection.paging.isPaged ? connection.paging.serverCount : connection.spools.count)")
            } else if connection.isRefreshing {
                ProgressView()
            } else {
                Text("Not connected.").foregroundStyle(.secondary)
            }
            if let warning = connection.server.transport.warning {
                TransportWarning(transport: connection.server.transport, text: warning)
            }
            Link(destination: connection.server.address.webURL) {
                Label("Open Spoolman in Safari", systemImage: "safari")
            }
        } header: {
            Text(connection.server.name)
        }
    }
}

struct ServerRow: View {
    let server: SavedServer
    let isSelected: Bool
    let hasSecret: Bool

    var body: some View {
        HStack {
            VStack(alignment: .leading, spacing: 2) {
                Text(server.name).font(.headline)
                Text(server.address.description).font(.subheadline).foregroundStyle(.secondary)
                HStack(spacing: 6) {
                    if let version = server.serverVersion {
                        Text("Spoolman \(version)")
                    }
                    if server.transport == .plainHTTP {
                        Label("HTTP", systemImage: "lock.open").foregroundStyle(.orange)
                    }
                }
                .font(.caption).foregroundStyle(.secondary)
            }
            Spacer()
            if hasSecret {
                Image(systemName: "key.fill").foregroundStyle(.secondary)
                    .accessibilityLabel("Has proxy sign-in")
            }
            if isSelected {
                Image(systemName: "checkmark").foregroundStyle(.tint)
                    .accessibilityLabel("Selected")
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}

/// A compact server picker for toolbars.
struct ServerSwitcher: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        if model.servers.count > 1 {
            Menu {
                Picker("Server", selection: Binding(get: { model.selectedServerID }, set: { model.select($0) })) {
                    ForEach(model.servers) { server in
                        Text(server.name).tag(Optional(server.id))
                    }
                }
            } label: {
                Label(model.selectedServer?.name ?? "Server", systemImage: "server.rack")
            }
            .accessibilityLabel("Switch server")
        }
    }
}

/// Whether the Home and Lock Screen widgets can share data with the app.
struct WidgetsSection: View {
    var body: some View {
        Section {
            if WidgetSnapshotSync.shared.isAvailable {
                Label("Widgets can read your spools", systemImage: "checkmark.circle")
            } else {
                Label("Widgets are not set up in this build", systemImage: "exclamationmark.triangle")
                    .foregroundStyle(.orange)
            }
        } header: {
            Text("Widgets")
        } footer: {
            Text("Home and Lock Screen widgets read a copy of the selected server's spools that the app saves in a shared App Group. App Groups need a paid Apple Developer Program membership, so a build signed with a free Personal Team cannot use them.")
        }
    }
}
