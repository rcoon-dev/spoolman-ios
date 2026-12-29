// Spoolman for iOS. Copyright (c) 2026 Shikkie. Personal use and modification allowed;
// no redistribution of modified versions; revenue-generating use needs a license. See LICENSE.

import Foundation
import Testing
@testable import SpoolmanKit

/// Scanning against a real Spoolman: looking up the spool or filament a label names, and finding
/// a filament by the article number on a product barcode.
@Suite(.serialized, .enabled(if: Contract.enabled))
struct ScanContractTests {
    private func makeFilament(_ client: SpoolmanClient, articleNumber: String?) async throws -> Filament {
        let tag = Contract.tag()
        return try await client.createFilament(FilamentCreate(
            name: "Scan \(tag)", material: "PLA", density: 1.24, diameter: 1.75, weight: 1000,
            articleNumber: articleNumber))
    }

    /// A valid EAN-13 built from a unique 12-digit body.
    private func uniqueEAN() -> String {
        let body = String(Int.random(in: 100_000_000_000...999_999_999_999))
        let values = body.compactMap { $0.wholeNumberValue }
        var sum = 0
        for (offset, value) in values.reversed().enumerated() {
            sum += offset % 2 == 0 ? value * 3 : value
        }
        return body + String((10 - sum % 10) % 10)
    }

    @Test func spoolLabelFindsTheSpool() async throws {
        let client = try Contract.client()
        let filament = try await makeFilament(client, articleNumber: nil)
        let spool = try await client.createSpool(SpoolCreate(filamentID: filament.id))
        let lookup = ScanLookup(client: client)

        for payload in ["WEB+SPOOLMAN:S-\(spool.id)", "web+spoolman:s-\(spool.id)",
                        "\(client.address.baseURL.absoluteString)/spool/show/\(spool.id)"] {
            guard case .spool(let found) = await lookup.resolve(LabelCode.parse(payload)) else {
                Issue.record("\(payload) did not find the spool"); continue
            }
            #expect(found.id == spool.id)
            #expect(found.filament.id == filament.id)
        }

        let missing = spool.id + 1_000_000
        #expect(await lookup.resolve(LabelCode.parse("WEB+SPOOLMAN:S-\(missing)")) == .spoolMissing(missing))

        try await client.deleteSpool(spool.id)
        #expect(await lookup.resolve(LabelCode.parse("WEB+SPOOLMAN:S-\(spool.id)")) == .spoolMissing(spool.id))
    }

    @Test func filamentLabelFindsTheFilament() async throws {
        let client = try Contract.client()
        let filament = try await makeFilament(client, articleNumber: nil)
        let lookup = ScanLookup(client: client)
        for payload in ["WEB+SPOOLMAN:F-\(filament.id)",
                        "\(client.address.baseURL.absoluteString)/filament/show/\(filament.id)"] {
            guard case .filament(let found) = await lookup.resolve(LabelCode.parse(payload)) else {
                Issue.record("\(payload) did not find the filament"); continue
            }
            #expect(found.id == filament.id)
        }
        let missing = filament.id + 1_000_000
        #expect(await lookup.resolve(LabelCode.parse("WEB+SPOOLMAN:F-\(missing)")) == .filamentMissing(missing))
    }

    @Test func barcodeFindsFilamentsByArticleNumber() async throws {
        let client = try Contract.client()
        let ean = uniqueEAN()
        let exact = try await makeFilament(client, articleNumber: ean)
        let spaced = try await makeFilament(client, articleNumber: ean.prefix(7) + " " + ean.suffix(6))
        let longer = try await makeFilament(client, articleNumber: ean + "0")
        let lookup = ScanLookup(client: client)

        guard case .articleMatches(let barcode, let matches) = await lookup.resolve(LabelCode.parse(ean)) else {
            Issue.record("expected article matches"); return
        }
        #expect(barcode.checkDigitValid)
        let ids = Set(matches.map(\.id))
        #expect(ids.contains(exact.id))
        #expect(ids.contains(spaced.id))
        #expect(!ids.contains(longer.id))

        // UPC-A form of an EAN-13 stored with its leading zero, and the reverse.
        let upc = "0" + String(Int.random(in: 10_000_000_000...99_999_999_999))
        let upcFixed = String(upc.prefix(11)) + checkDigit(String(upc.prefix(11)))
        let stored = try await makeFilament(client, articleNumber: upcFixed)
        guard case .articleMatches(_, let upcMatches) = await lookup.resolve(LabelCode.parse("0" + upcFixed)) else {
            Issue.record("expected article matches"); return
        }
        #expect(upcMatches.map(\.id).contains(stored.id))

        let unknown = uniqueEAN()
        guard case .articleMatches(_, let none) = await lookup.resolve(LabelCode.parse(unknown)) else {
            Issue.record("expected article matches"); return
        }
        #expect(none.isEmpty)
    }

    private func checkDigit(_ body: String) -> String {
        let values = body.compactMap { $0.wholeNumberValue }
        var sum = 0
        for (offset, value) in values.reversed().enumerated() {
            sum += offset % 2 == 0 ? value * 3 : value
        }
        return String((10 - sum % 10) % 10)
    }

    @Test func lookupThroughTheBasePathProxy() async throws {
        guard let proxy = Contract.proxyURL else { return }
        let credentials = ProxyCredentials.make(
            .basic(username: Contract.env["SPOOLMAN_CONTRACT_PROXY_USER"] ?? ""),
            secret: Contract.env["SPOOLMAN_CONTRACT_PROXY_PASSWORD"])
        let direct = try Contract.client()
        let filament = try await makeFilament(direct, articleNumber: nil)
        let spool = try await direct.createSpool(SpoolCreate(filamentID: filament.id))

        let client = try Contract.client(credentials: credentials, url: proxy)
        let lookup = ScanLookup(client: client)
        let label = "\(client.address.baseURL.absoluteString)/spool/show/\(spool.id)"
        guard case .spool(let found) = await lookup.resolve(LabelCode.parse(label)) else {
            Issue.record("\(label) did not find the spool through the proxy"); return
        }
        #expect(found.id == spool.id)
        // The same path without the proxy's base path is a different server.
        let root = LabelCode.parse("\(client.address.baseURL.scheme ?? "http")://\(client.address.host):\(client.address.baseURL.port ?? 80)/spool/show/\(spool.id)")
        guard case .otherServer = await lookup.resolve(root) else {
            Issue.record("expected the label without the base path to count as another server"); return
        }
        try await direct.deleteSpool(spool.id)
    }
}
