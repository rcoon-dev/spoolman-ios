// Spoolman for iOS. Copyright (c) 2026 Shikkie. Personal use and modification allowed;
// no redistribution of modified versions; revenue-generating use needs a license. See LICENSE.

import Foundation
import Testing
@testable import SpoolmanKit

@MainActor
struct ServerRegistryTests {
    private func tempFile() -> URL {
        FileManager.default.temporaryDirectory
            .appendingPathComponent("spoolman-tests-\(UUID().uuidString)/servers.json")
    }

    @Test func addPersistsWithoutTheSecret() throws {
        let file = tempFile()
        let secrets = InMemorySecretStore()
        let registry = ServerRegistry(fileURL: file, secrets: secrets)
        let home = SavedServer(name: "spoolbox", address: try ServerAddress("spoolbox"), auth: .basic(username: "proxyuser"))
        try registry.add(home, secret: "s3cret pass\n")
        #expect(registry.selected?.id == home.id)
        #expect(registry.secret(for: home) == "s3cret pass")
        #expect(registry.hasSecret(home))

        let text = try String(contentsOf: file, encoding: .utf8)
        #expect(!text.contains("s3cret"))
        #expect(text.contains("\"http://spoolbox:7912\""))
        #expect(text.contains("proxyuser"))

        let reloaded = ServerRegistry(fileURL: file, secrets: secrets)
        #expect(reloaded.servers == [home])
        #expect(reloaded.selectedID == home.id)
        #expect(reloaded.secret(for: home) == "s3cret pass")
    }

    @Test func noAuthStoresNoSecret() throws {
        let secrets = InMemorySecretStore()
        let registry = ServerRegistry(fileURL: tempFile(), secrets: secrets)
        let lan = SavedServer(name: "lan", address: try ServerAddress("10.0.0.2"))
        try registry.add(lan, secret: "ignored")
        #expect(secrets.accounts.isEmpty)
        var withHeader = lan
        withHeader.auth = .header(name: "X-Api-Key")
        try registry.update(withHeader)
        try registry.updateSecret(lan.id, secret: "abc")
        #expect(registry.secret(for: withHeader) == "abc")
        // Back to no auth: the secret goes too.
        try registry.update(lan)
        #expect(secrets.accounts.isEmpty)
        try registry.updateSecret(lan.id, secret: "")
        #expect(secrets.accounts.isEmpty)
    }

    @Test func renameSelectMoveForget() throws {
        let secrets = InMemorySecretStore()
        let registry = ServerRegistry(fileURL: tempFile(), secrets: secrets)
        let a = SavedServer(name: "a", address: try ServerAddress("a"), auth: .header(name: "X-Key"))
        let b = SavedServer(name: "b", address: try ServerAddress("b"), auth: .header(name: "X-Key"))
        let c = SavedServer(name: "c", address: try ServerAddress("c"), auth: .header(name: "X-Key"))
        for server in [a, b, c] { try registry.add(server, secret: "t-\(server.name)") }
        #expect(registry.selectedID == c.id)
        try registry.rename(a.id, to: "  Garage  ")
        try registry.rename(a.id, to: "   ")
        #expect(registry.server(a.id)?.name == "Garage")
        try registry.select(a.id)
        #expect(registry.selected?.id == a.id)
        try registry.move(fromOffsets: IndexSet(integer: 2), toOffset: 0)
        #expect(registry.servers.map(\.name) == ["c", "Garage", "b"])
        try registry.forget(a.id)
        #expect(registry.servers.map(\.name) == ["c", "b"])
        #expect(registry.selectedID == c.id)
        #expect(secrets.accounts.count == 2)
        #expect(!secrets.accounts.contains(a.secretAccount))
    }

    @Test func clientSendsCredentialsFromTheStore() async throws {
        let secrets = InMemorySecretStore()
        let registry = ServerRegistry(fileURL: tempFile(), secrets: secrets)
        let info = String(decoding: try Fixture.data("info"), as: UTF8.self)
        let stub = StubServer { _ in .json(200, info) }
        let server = SavedServer(name: "stub", address: try ServerAddress(stub.baseURL.absoluteString),
                                 auth: .basic(username: "u"))
        try registry.add(server, secret: "one")
        let client = registry.client(for: server, session: SpoolmanClient.makeSession(protocolClasses: [StubProtocol.self]))
        _ = try await client.info()
        try registry.updateSecret(server.id, secret: "two")
        _ = try await client.info()
        let seen = stub.requests.map { $0.headers["Authorization"] }
        #expect(seen == ["Basic " + Data("u:one".utf8).base64EncodedString(),
                         "Basic " + Data("u:two".utf8).base64EncodedString()])
    }

    @Test func noteConnectedAndSuggestedNames() throws {
        let registry = ServerRegistry(fileURL: tempFile(), secrets: InMemorySecretStore())
        let server = SavedServer(name: "x", address: try ServerAddress("x"))
        try registry.add(server, secret: nil)
        registry.noteConnected(server.id, version: "0.27.1")
        #expect(registry.server(server.id)?.serverVersion == "0.27.1")
        #expect(registry.server(server.id)?.lastConnectedAt != nil)
        #expect(SavedServer.suggestedName(for: try ServerAddress("spoolman.example.ts.net")) == "spoolman")
        #expect(SavedServer.suggestedName(for: try ServerAddress("192.168.1.17")) == "192.168.1.17")
    }

    @Test func oldFilesWithoutAuthStillLoad() throws {
        let file = tempFile()
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        let id = UUID()
        try Data(#"{"version":1,"servers":[{"id":"\#(id.uuidString)","name":"old","address":"http://old:7912"}]}"#.utf8).write(to: file)
        let registry = ServerRegistry(fileURL: file, secrets: InMemorySecretStore())
        #expect(registry.servers.first?.auth == ProxyAuth.none)
        #expect(registry.loadError == nil)
    }
}
