// Spoolman for iOS. Copyright (c) 2026 Shikkie. Personal use and modification allowed;
// no redistribution of modified versions; revenue-generating use needs a license. See LICENSE.

import Foundation
import Testing
@testable import SpoolmanKit

struct ConnectionCheckTests {
    func fixture(_ name: String) -> String {
        String(decoding: (try? Fixture.data(name)) ?? Data(), as: UTF8.self)
    }

    @Test func okReportsVersionCountAndDatabase() async throws {
        let info = fixture("info"), health = fixture("health"), spools = fixture("spools")
        let stub = StubServer { seen in
            switch seen.target {
            case "/api/v1/info": return .json(200, info)
            case "/api/v1/health": return .json(200, health)
            default: return .jsonHeaders(200, spools, ["X-Total-Count": "4"])
            }
        }
        let report = await ConnectionCheck.run(stub.client())
        #expect(report.isOK)
        #expect(report.info?.version == "0.27.1")
        #expect(report.spoolCount == 4)
        #expect(report.message == "Connected to Spoolman 0.27.1, 4 spools, SQLite.")
        #expect(stub.requests.last?.target == "/api/v1/spool?allow_archived=true&limit=1")
    }

    @Test func credentialsAndWrongApps() async throws {
        let proxy = StubServer { _ in .typed(401, "text/html", "<html>401</html>") }
        #expect(await ConnectionCheck.run(proxy.client()).outcome == .needsCredentials)
        let other = StubServer { _ in .typed(404, "text/plain", "Not Found") }
        #expect(await ConnectionCheck.run(other.client()).outcome == .notSpoolman)
        let html = StubServer { _ in .typed(200, "text/html", "<!doctype html><h1>Welcome to nginx</h1>") }
        #expect(await ConnectionCheck.run(html.client()).outcome == .notSpoolman)
        let down = StubServer { _ in .fail(.timedOut) }
        #expect(await ConnectionCheck.run(down.client()).outcome == .failed(.unreachable("It didn't answer in time.")))
    }

    @Test func unhealthy() async throws {
        let info = fixture("info")
        let stub = StubServer { seen in
            seen.target == "/api/v1/info" ? .json(200, info) : .json(200, #"{"status":"unhealthy"}"#)
        }
        let report = await ConnectionCheck.run(stub.client())
        #expect(report.outcome == .unhealthy)
        #expect(report.info != nil)
    }

    @Test func updateAndOldVersionNotes() {
        var info = ServerInfo(version: "0.11.2", updateAvailable: true)
        info.latestVersion = "0.27.1"
        let report = ConnectionReport(outcome: .ok, info: info, spoolCount: 1)
        #expect(report.message.contains("1 spool,"))
        #expect(report.message.contains("Spoolman 0.27.1 is available."))
        #expect(report.message.contains("older than 0.12.0"))
    }
}

struct ServerFeaturesTests {
    @Test func versions() {
        #expect(ServerFeatures(version: "0.27.1").hasMeasure)
        #expect(ServerFeatures(version: "0.17.0").hasMeasure)
        #expect(!ServerFeatures(version: "0.16.3").hasMeasure)
        #expect(ServerFeatures(version: "v0.28.0-rc1").version == [0, 28, 0])
        #expect(ServerFeatures(version: "dev").version.isEmpty)
        #expect(ServerFeatures(version: "dev").isSupported)
        #expect(!ServerFeatures(version: "0.11.9").isSupported)
    }
}

struct ServerDraftTests {
    @Test func namesAndAddressProblems() {
        #expect(ServerDraft(address: "spoolbox").resolvedName == "spoolbox")
        #expect(ServerDraft(name: " Garage ", address: "spoolbox").resolvedName == "Garage")
        #expect(ServerDraft(address: "").addressProblem == nil)
        #expect(!ServerDraft(address: "").canCheck)
        #expect(ServerDraft(address: "http://u:p@h").addressProblem?.hasPrefix("Don't put") == true)
        #expect(ServerDraft(address: "ftp://h").addressProblem == "Use http:// or https://.")
        #expect(ServerDraft(address: "http://spoolman.example.com").addressProblem?.hasPrefix("Plain HTTP") == true)
        #expect(ServerDraft(address: "https://spoolman.example.com").canCheck)
        #expect(ServerDraft(address: "192.168.1.17:7912").canCheck)
        #expect(ServerDraft(address: "http://spoolman.example.ts.net:7912").transport == .tailscale)
    }

    @Test func authFields() {
        var draft = ServerDraft(address: "https://x.example.com", authKind: .basic)
        #expect(draft.authProblem == "Enter the user name.")
        draft.username = "a:b"
        #expect(draft.authProblem?.contains("colon") == true)
        draft.username = " proxyuser "
        #expect(draft.authProblem == nil)
        #expect(draft.auth == .basic(username: "proxyuser"))
        draft.authKind = .header
        draft.headerName = "Content-Type"
        #expect(draft.authProblem != nil)
        #expect(!draft.canCheck)
        draft.headerName = "X-Api-Key"
        #expect(draft.canCheck)
        #expect(draft.auth == .header(name: "X-Api-Key"))
    }

    @Test func secretChanges() throws {
        #expect(ServerDraft(authKind: .basic, secret: " pass ").secretChange(isEditing: false) == .some(" pass "))
        #expect(ServerDraft(authKind: .basic, secret: "").secretChange(isEditing: false) == .some(nil))
        #expect(ServerDraft(authKind: .basic, secret: "").secretChange(isEditing: true) == nil)
        #expect(ServerDraft(authKind: .basic, secret: "", removeSecret: true).secretChange(isEditing: true) == .some(nil))
        #expect(ServerDraft(authKind: .none, secret: "x").secretChange(isEditing: true) == .some(nil))
        let saved = SavedServer(name: "n", address: try ServerAddress("spoolbox"), auth: .header(name: "X-Api-Key"))
        let editing = ServerDraft(editing: saved)
        #expect(editing.address == "http://spoolbox:7912")
        #expect(editing.authKind == .header)
        #expect(editing.headerName == "X-Api-Key")
    }
}
