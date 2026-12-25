// Spoolman for iOS. Copyright (c) 2026 Shikkie. Personal use and modification allowed;
// no redistribution of modified versions; revenue-generating use needs a license. See LICENSE.

import SwiftUI
import SpoolmanKit

/// Add a server, or edit one. Checks the connection against `/api/v1/info` before saving;
/// "Save anyway" covers a server that is off right now.
struct ServerFormView: View {
    /// The server being edited, or nil to add one.
    let existing: SavedServer?
    /// Whether the server being edited has a stored proxy secret.
    var hasStoredSecret = false
    /// Builds a client with the stored secret, to test an edit that leaves the secret blank.
    var storedSecretClient: (ServerAddress, ProxyAuth) -> SpoolmanClient? = { _, _ in nil }
    var isOnboarding = false
    /// Saves the server and the secret change (`.some(nil)` removes it, nil keeps it).
    let onSave: (SavedServer, String??) throws -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var draft = ServerDraft()
    @State private var report: ConnectionReport?
    @State private var checking = false
    @State private var saveError: String?
    @FocusState private var focused: Field?

    private enum Field { case name, address, username, headerName, secret }

    var body: some View {
        Form {
            if isOnboarding {
                Section {
                    VStack(alignment: .leading, spacing: 8) {
                        Image(systemName: "circle.circle").font(.system(size: 44)).foregroundStyle(.tint)
                        Text("Connect to Spoolman").font(.title2.bold())
                        Text("Enter the address of your Spoolman server, the same one you open in a browser. A bare host gets port 7912.")
                            .foregroundStyle(.secondary)
                    }
                    .padding(.vertical, 8)
                    .accessibilityElement(children: .combine)
                }
            }
            Section {
                TextField("192.168.1.20 or https://host/spoolman", text: $draft.address)
                    .keyboardType(.URL)
                    .textContentType(.URL)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .focused($focused, equals: .address)
                    .submitLabel(.next)
                    .onSubmit { focused = .name }
                    .accessibilityLabel("Address")
            } header: {
                Text("Address")
            } footer: {
                VStack(alignment: .leading, spacing: 4) {
                    if let problem = draft.addressProblem {
                        Text(problem).foregroundStyle(.red)
                    } else if let transport = draft.transport, let warning = transport.warning {
                        TransportWarning(transport: transport, text: warning)
                    }
                    if let address = draft.parsedAddress, draft.addressProblem == nil {
                        Text("API: \(address.apiURL.absoluteString)").font(.caption).foregroundStyle(.secondary)
                    }
                }
            }
            Section("Name") {
                TextField(draft.parsedAddress.map(SavedServer.suggestedName(for:)) ?? "Workshop", text: $draft.name)
                    .focused($focused, equals: .name)
                    .submitLabel(.done)
                    .accessibilityLabel("Name")
            }
            proxySection
            Section {
                Button {
                    Task { await check() }
                } label: {
                    HStack {
                        Text(existing == nil ? "Connect" : "Check and save")
                        Spacer()
                        if checking { ProgressView() }
                    }
                }
                .disabled(!draft.canCheck || checking)
                if let report, !report.isOK {
                    Button("Save anyway") { save(report: report) }
                        .disabled(!draft.canCheck)
                }
            } footer: {
                if let report {
                    Label(report.message, systemImage: report.isOK ? "checkmark.circle" : "exclamationmark.triangle")
                        .foregroundStyle(report.isOK ? Color.green : Color.orange)
                }
                if let saveError {
                    Text(saveError).foregroundStyle(.red)
                }
            }
        }
        .navigationTitle(existing == nil ? "Add Server" : "Edit Server")
        .navigationBarTitleDisplayMode(isOnboarding ? .large : .inline)
        .toolbar {
            if !isOnboarding {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
            }
        }
        .onAppear {
            if let existing, draft.address.isEmpty { draft = ServerDraft(editing: existing) }
            if existing == nil { focused = .address }
        }
        .onChange(of: draft) { _, _ in report = nil }
    }

    @ViewBuilder private var proxySection: some View {
        Section {
            Picker("Sign-in", selection: $draft.authKind) {
                ForEach(ServerDraft.AuthKind.allCases) { kind in
                    Text(kind.label).tag(kind)
                }
            }
            switch draft.authKind {
            case .none:
                EmptyView()
            case .basic:
                TextField("User name", text: $draft.username)
                    .textContentType(.username)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .focused($focused, equals: .username)
                secretField(placeholder: "Password")
            case .header:
                TextField("Header name", text: $draft.headerName)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .focused($focused, equals: .headerName)
                secretField(placeholder: "Header value, e.g. Bearer abc…")
            }
            if draft.authKind != .none, hasStoredSecret {
                Toggle("Remove stored secret", isOn: $draft.removeSecret)
            }
        } header: {
            Text("Proxy sign-in")
        } footer: {
            VStack(alignment: .leading, spacing: 4) {
                if let problem = draft.authProblem {
                    Text(problem).foregroundStyle(.red)
                }
                Text("Spoolman has no login. Use this only when a reverse proxy in front of it asks for one. The password or header value is kept in the Keychain on this device and sent only as a request header.")
            }
        }
    }

    private func secretField(placeholder: String) -> some View {
        SecureField(hasStoredSecret ? "Stored (leave blank to keep)" : placeholder, text: $draft.secret)
            .textContentType(.password)
            .textInputAutocapitalization(.never)
            .autocorrectionDisabled()
            .focused($focused, equals: .secret)
            .accessibilityLabel(placeholder)
    }

    private func check() async {
        guard let address = draft.parsedAddress else { return }
        checking = true
        defer { checking = false }
        let auth = draft.auth
        let client: SpoolmanClient
        switch draft.secretChange(isEditing: existing != nil) {
        case .some(let secret):
            let credentials = ProxyCredentials.make(auth, secret: secret)
            client = SpoolmanClient(address: address, credentials: { credentials })
        case .none:
            client = storedSecretClient(address, auth) ?? SpoolmanClient(address: address)
        }
        let result = await ConnectionCheck.run(client)
        report = result
        if result.isOK { save(report: result) }
    }

    private func save(report: ConnectionReport) {
        guard let address = draft.parsedAddress else { return }
        var server = existing ?? SavedServer(name: draft.resolvedName, address: address)
        server.name = draft.resolvedName
        server.address = address
        server.auth = draft.auth
        if report.isOK {
            server.lastConnectedAt = Date()
            if let version = report.info?.version { server.serverVersion = version }
        }
        do {
            try onSave(server, draft.secretChange(isEditing: existing != nil))
            if !isOnboarding { dismiss() }
        } catch {
            saveError = "Could not save: \(error.localizedDescription)"
        }
    }
}

/// The per-server HTTP warning: orange for plain HTTP, green-ish note for Tailscale, red when
/// iOS will block it.
struct TransportWarning: View {
    let transport: TransportSecurity
    let text: String

    var body: some View {
        Label(text, systemImage: icon)
            .font(.footnote)
            .foregroundStyle(color)
    }

    private var icon: String {
        switch transport {
        case .encrypted: return "lock.fill"
        case .tailscale: return "lock.shield"
        case .plainHTTP: return "lock.open.trianglebadge.exclamationmark"
        case .blocked: return "xmark.octagon"
        }
    }

    private var color: Color {
        switch transport {
        case .encrypted, .tailscale: return .secondary
        case .plainHTTP: return .orange
        case .blocked: return .red
        }
    }
}
