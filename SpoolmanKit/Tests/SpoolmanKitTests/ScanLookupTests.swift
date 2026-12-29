// Spoolman for iOS. Copyright (c) 2026 Shikkie. Personal use and modification allowed;
// no redistribution of modified versions; revenue-generating use needs a license. See LICENSE.

import Foundation
import Testing
@testable import SpoolmanKit

@Suite struct ScanLookupTests {
    private func text(_ name: String) throws -> String {
        String(decoding: try Fixture.data(name), as: UTF8.self)
    }

    @Test func spoolLabelLooksUpTheSpool() async throws {
        let spool = try text("spool")
        let stub = StubServer { seen in
            seen.target == "/api/v1/spool/1" ? .json(200, spool) : .json(404, #"{"message":"No spool with ID found."}"#)
        }
        let lookup = ScanLookup(client: stub.client())
        let outcome = await lookup.resolve(LabelCode.parse("web+spoolman:s-1"))
        guard case .spool(let found) = outcome else { Issue.record("got \(outcome)"); return }
        #expect(found.id == 1)
    }

    @Test func missingSpoolAndFilament() async throws {
        let stub = StubServer { _ in .json(404, #"{"message":"Not found."}"#) }
        let lookup = ScanLookup(client: stub.client())
        #expect(await lookup.resolve(LabelCode.parse("WEB+SPOOLMAN:S-77")) == .spoolMissing(77))
        #expect(await lookup.resolve(LabelCode.parse("WEB+SPOOLMAN:F-78")) == .filamentMissing(78))
    }

    @Test func filamentLabelLooksUpTheFilament() async throws {
        let filament = try text("filament")
        let stub = StubServer { seen in
            seen.target == "/api/v1/filament/1" ? .json(200, filament) : .json(404, #"{"message":"no"}"#)
        }
        let lookup = ScanLookup(client: stub.client())
        let url = "http://\(stub.host):7912/filament/show/1"
        guard case .filament(let found) = await lookup.resolve(LabelCode.parse(url)) else {
            Issue.record("filament not found"); return
        }
        #expect(found.id == 1)
    }

    @Test func labelForAnotherServerIsNotLookedUp() async throws {
        let spool = try text("spool")
        let stub = StubServer { _ in .json(200, spool) }
        let lookup = ScanLookup(client: stub.client())
        let code = LabelCode.parse("https://other.example/spoolman/spool/show/1")
        guard case .otherServer(let target, let location) = await lookup.resolve(code) else {
            Issue.record("expected otherServer"); return
        }
        #expect(target == .spool(1))
        #expect(location.display == "other.example/spoolman")
        #expect(stub.requests.isEmpty)

        guard case .spool = await lookup.resolve(code, allowOtherServer: true) else {
            Issue.record("expected lookup when allowed"); return
        }
    }

    @Test func offlineIsReported() async throws {
        let stub = StubServer { _ in .fail(.notConnectedToInternet) }
        let lookup = ScanLookup(client: stub.client())
        guard case .failed(let error) = await lookup.resolve(LabelCode.parse("WEB+SPOOLMAN:S-1")) else {
            Issue.record("expected failure"); return
        }
        #expect(error.isConnectionProblemForTest)
    }

    @Test func barcodeMatchesArticleNumberExactly() async throws {
        // The server's partial search also returns a longer article number; only the exact one matches.
        let list = """
        [{"id": 5, "registered": "2026-12-09T03:09:06Z", "density": 1.24, "diameter": 1.75,
          "article_number": "4006381333931", "extra": {}},
         {"id": 6, "registered": "2026-12-09T03:09:06Z", "density": 1.24, "diameter": 1.75,
          "article_number": "40063813339310", "extra": {}}]
        """
        let stub = StubServer { seen in
            seen.target == "/api/v1/filament" ? .json(200, list) : .json(404, "{}")
        }
        let lookup = ScanLookup(client: stub.client())
        guard case .articleMatches(let barcode, let matches) = await lookup.resolve(LabelCode.parse("4006381333931")) else {
            Issue.record("expected article matches"); return
        }
        #expect(barcode.digits == "4006381333931")
        #expect(matches.map(\.id) == [5])
        #expect(stub.requests.first?.target == "/api/v1/filament")
    }

    @Test func barcodeMatchesStoredArticleWithoutLeadingZero() async throws {
        let list = """
        [{"id": 8, "registered": "2026-12-09T03:09:06Z", "density": 1.24, "diameter": 1.75,
          "article_number": "36000291452", "extra": {}}]
        """
        let stub = StubServer { _ in .json(200, list) }
        let lookup = ScanLookup(client: stub.client())
        guard case .article(let barcode, let matches) = await lookup.resolveForNewSpool(LabelCode.parse("036000291452")) else {
            Issue.record("expected article result"); return
        }
        #expect(barcode.digits == "036000291452")
        #expect(matches.map(\.id) == [8])
    }

    @Test func spoolLabelWhileAddingUsesItsFilament() async throws {
        let spool = try text("spool")
        let stub = StubServer { _ in .json(200, spool) }
        let lookup = ScanLookup(client: stub.client())
        guard case .filament(let filament) = await lookup.resolveForNewSpool(LabelCode.parse("WEB+SPOOLMAN:S-1")) else {
            Issue.record("expected filament"); return
        }
        #expect(filament.id == 1)
        #expect(await lookup.resolve(LabelCode.parse("nothing")) == .unknown("nothing"))
    }
}

extension SpoolmanError {
    var isConnectionProblemForTest: Bool {
        if case .unreachable = self { return true }
        return false
    }
}
