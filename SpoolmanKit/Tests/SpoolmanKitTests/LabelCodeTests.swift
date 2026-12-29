// Spoolman for iOS. Copyright (c) 2026 Shikkie. Personal use and modification allowed;
// no redistribution of modified versions; revenue-generating use needs a license. See LICENSE.

import Foundation
import Testing
@testable import SpoolmanKit

@Suite struct LabelCodeTests {
    private func label(_ text: String) -> (ScanTarget, LabelLocation?)? {
        if case .label(let target, let location) = LabelCode.parse(text) { return (target, location) }
        return nil
    }

    @Test func schemeLabels() {
        #expect(label("WEB+SPOOLMAN:S-12")?.0 == .spool(12))
        #expect(label("WEB+SPOOLMAN:F-7")?.0 == .filament(7))
        #expect(label("web+spoolman:s-12")?.0 == .spool(12))
        #expect(label("Web+Spoolman:f-7")?.0 == .filament(7))
        #expect(label("  WEB+SPOOLMAN:S-3\n")?.0 == .spool(3))
        #expect(label("WEB+SPOOLMAN:S-12")?.1 == nil)
    }

    @Test func badSchemeLabelsAreNotLabels() {
        for text in ["WEB+SPOOLMAN:S-", "WEB+SPOOLMAN:S-0", "WEB+SPOOLMAN:V-3", "WEB+SPOOLMAN:S-12a",
                     "WEB+SPOOLMAN:S--4", "WEB+SPOOLMAN:S-+4", "WEB+SPOOLMAN:X-1", "WEB+SPOOLMAN:S-99999999999999999999"] {
            #expect(label(text) == nil, "\(text)")
        }
    }

    @Test func spoolShowURLs() throws {
        let plain = try #require(label("http://spoolman.example:7912/spool/show/42"))
        #expect(plain.0 == .spool(42))
        #expect(plain.1 == LabelLocation(scheme: "http", host: "spoolman.example", port: 7912, basePath: ""))

        let based = try #require(label("https://Prints.Example.com/spoolman/spool/show/5/"))
        #expect(based.0 == .spool(5))
        #expect(based.1?.host == "prints.example.com")
        #expect(based.1?.basePath == "/spoolman")
        #expect(based.1?.port == nil)

        let deep = try #require(label("https://example.com/tools/spoolman/SPOOL/SHOW/9?x=1#top"))
        #expect(deep.0 == .spool(9))
        #expect(deep.1?.basePath == "/tools/spoolman")
    }

    @Test func filamentShowURLs() throws {
        let hit = try #require(label("https://example.com/spoolman/filament/show/11"))
        #expect(hit.0 == .filament(11))
        #expect(hit.1?.basePath == "/spoolman")
    }

    @Test func otherURLsAreNotLabels() {
        for text in ["https://example.com/vendor/show/3", "https://example.com/spool/edit/3",
                     "https://example.com/spool/show/", "https://example.com/spool/show/abc",
                     "ftp://example.com/spool/show/3", "https://example.com/spool/show/3/extra",
                     "https://example.com/"] {
            #expect(label(text) == nil, "\(text)")
        }
    }

    @Test func differentServerDetection() throws {
        let local = try ServerAddress("http://spoolman.example:7912")
        let based = try ServerAddress("https://prints.example.com/spoolman")

        func location(_ text: String) throws -> LabelLocation {
            try #require(label(text)?.1)
        }
        #expect(!LabelCode.isDifferentServer(try location("http://spoolman.example:7912/spool/show/1"), than: local))
        #expect(!LabelCode.isDifferentServer(try location("https://SPOOLMAN.example:7912/spool/show/1"), than: local))
        #expect(LabelCode.isDifferentServer(try location("http://other.example:7912/spool/show/1"), than: local))
        #expect(LabelCode.isDifferentServer(try location("http://spoolman.example:8000/spool/show/1"), than: local))
        #expect(LabelCode.isDifferentServer(try location("http://spoolman.example:7912/spoolman/spool/show/1"), than: local))

        #expect(!LabelCode.isDifferentServer(try location("https://prints.example.com/spoolman/filament/show/1"), than: based))
        #expect(!LabelCode.isDifferentServer(try location("https://prints.example.com/spoolman/filament/show/1/"), than: based))
        #expect(LabelCode.isDifferentServer(try location("https://prints.example.com/spool/show/1"), than: based))
        #expect(LabelCode.isDifferentServer(try location("https://prints.example.com/other/spool/show/1"), than: based))

        // A bare host gets port 7912; a label without a port doesn't contradict it.
        let bare = try ServerAddress("spoolman.local")
        #expect(!LabelCode.isDifferentServer(try location("http://spoolman.local:7912/spool/show/1"), than: bare))
        // Default HTTPS port left out of the saved address.
        let https = try ServerAddress("https://prints.example.com")
        #expect(!LabelCode.isDifferentServer(try location("https://prints.example.com:443/spool/show/1"), than: https))
    }

    @Test func productBarcodes() throws {
        guard case .product(let ean) = LabelCode.parse("4006381333931") else {
            Issue.record("EAN-13 not recognised"); return
        }
        #expect(ean.digits == "4006381333931")
        #expect(ean.checkDigitValid)

        guard case .product(let upc) = LabelCode.parse("0360 0029 1452") else {
            Issue.record("UPC-A not recognised"); return
        }
        #expect(upc.digits == "036000291452")
        #expect(upc.checkDigitValid)

        guard case .product(let bad) = LabelCode.parse("4006381333932") else {
            Issue.record("digits not recognised"); return
        }
        #expect(!bad.checkDigitValid)

        guard case .product(let ean8) = LabelCode.parse("96385074") else {
            Issue.record("EAN-8 not recognised"); return
        }
        #expect(ean8.checkDigitValid)

        #expect(LabelCode.parse("12345") == .unknown("12345"))
        #expect(LabelCode.parse("hello world") == .unknown("hello world"))
        #expect(LabelCode.parse("ABC-12345678") == .unknown("ABC-12345678"))
    }

    @Test func gtinNormalisation() {
        #expect(ProductBarcode.gtin14("036000291452") == "00036000291452")
        #expect(ProductBarcode.gtin14("0036000291452") == "00036000291452")
        #expect(ProductBarcode.gtin14("12a") == nil)
        #expect(ProductBarcode.gtin14("") == nil)
    }

    @Test func articleMatching() {
        #expect(ArticleMatch.matches("4006381333931", code: "4006381333931"))
        #expect(ArticleMatch.matches(" 4006381333931 ", code: "4006381333931"))
        #expect(ArticleMatch.matches("4-006381-333931", code: "4006381333931"))
        #expect(ArticleMatch.matches("036000291452", code: "0036000291452"))
        #expect(ArticleMatch.matches("AB12", code: "ab12"))
        #expect(!ArticleMatch.matches("400638133393", code: "4006381333931"))
        #expect(!ArticleMatch.matches("40063813339310", code: "4006381333931"))
        #expect(!ArticleMatch.matches(nil, code: "4006381333931"))
        #expect(!ArticleMatch.matches("", code: "4006381333931"))

        let filaments = [
            Filament(id: 1, articleNumber: "4006381333931"),
            Filament(id: 2, articleNumber: "40063813339310"),
            Filament(id: 3, articleNumber: nil),
            Filament(id: 4, articleNumber: "04006381333931"),
        ]
        #expect(ArticleMatch.matches("4006381333931", in: filaments).map(\.id) == [1, 4])
    }
}
