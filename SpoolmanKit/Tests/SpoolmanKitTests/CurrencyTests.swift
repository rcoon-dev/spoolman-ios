// Spoolman for iOS. Copyright (c) 2026 Shikkie. Personal use and modification allowed;
// no redistribution of modified versions; revenue-generating use needs a license. See LICENSE.

import Foundation
import Testing
@testable import SpoolmanKit

private final class CurrencyReply: @unchecked Sendable {
    private let lock = NSLock()
    private var reply: StubServer.Reply

    init(_ reply: StubServer.Reply) { self.reply = reply }

    func set(_ value: StubServer.Reply) {
        lock.lock()
        reply = value
        lock.unlock()
    }

    func get() -> StubServer.Reply {
        lock.lock()
        defer { lock.unlock() }
        return reply
    }

    static func currency(_ code: String) throws -> StubServer.Reply {
        let encoded = String(decoding: try JSONEncoder().encode(code), as: UTF8.self)
        let body: [String: JSONValue] = [
            "value": .string(encoded), "is_set": .bool(true), "type": .string("string")
        ]
        return .data(200, try JSONEncoder().encode(body))
    }
}

struct CurrencyTests {
    private let locales = ["en_US", "de_DE", "ja_JP", "fr_CH"]

    private func money(_ code: String?, _ locale: String) -> CurrencyFormatter {
        CurrencyFormatter(currency: code, locale: Locale(identifier: locale))
    }

    @Test func normalizesCodes() {
        #expect(CurrencyFormatter.normalize(" eur \n") == "EUR")
        #expect(CurrencyFormatter.normalize("USD") == "USD")
        #expect(CurrencyFormatter.normalize("jpy") == "JPY")
        #expect(CurrencyFormatter.normalize("CHF") == "CHF")
        let invalid: [String?] = [nil, "", "  ", "EU", "EURO", "ZZZ", "ABC", "$", "€", "12$", "E1R", "XXX"]
        for code in invalid {
            #expect(CurrencyFormatter.normalize(code) == nil, "code: \(String(describing: code))")
        }
    }

    @Test(arguments: ["en_US", "de_DE", "ja_JP", "fr_CH"])
    func formatsInEachLocale(localeID: String) throws {
        let locale = Locale(identifier: localeID)
        let decimal = try #require(locale.decimalSeparator)
        for code in ["EUR", "USD", "CHF"] {
            let formatter = CurrencyFormatter(currency: code, locale: locale)
            let text = formatter.string(1234.5)
            #expect(text.contains("234" + decimal + "50"), "\(localeID) \(code): \(text)")
            let symbol = try #require(formatter.symbol)
            #expect(text.contains(symbol) || text.contains(code), "\(localeID) \(code): \(text)")
            #expect(formatter.parse(text) == 1234.5, "\(localeID) \(code): \(text)")
            #expect(formatter.perKilogram(20).hasSuffix("/kg"))
            #expect(formatter.inputSuffix?.contains(code) == true)
        }
    }

    @Test func usesServerCurrencyWithDeviceLocale() {
        let us = money("USD", "en_US")
        let german = money("EUR", "de_DE")
        #expect(us.string(19.99).contains("19.99"))
        #expect(us.string(19.99).contains("$"))
        #expect(german.string(19.99).contains("19,99"))
        #expect(german.string(19.99).contains("€"))

        // A German server currency on a US device, and a US currency on a German device.
        #expect(money("EUR", "en_US").string(19.99).contains("19.99"))
        #expect(money("EUR", "en_US").string(19.99).contains("€"))
        #expect(money("USD", "de_DE").string(19.99).contains("19,99"))
        #expect(money("USD", "de_DE").string(19.99).contains("$"))

        #if canImport(Darwin)
        #expect(us.string(19.99) == "$19.99")
        #endif
    }

    @Test func respectsCurrencyFractionDigits() {
        let yen = money("JPY", "ja_JP").string(1234)
        #expect(yen.contains("1,234"))
        #expect(!yen.contains(".00"))
        #expect(money("KWD", "en_US").string(1.234).contains("1.234"))
    }

    @Test(arguments: ["en_US", "de_DE", "ja_JP", "fr_CH"])
    func missingAndInvalidCodesArePlainNumbers(localeID: String) throws {
        let locale = Locale(identifier: localeID)
        let decimal = try #require(locale.decimalSeparator)
        let invalid: [String?] = [nil, "", "ZZZ", "not a currency"]
        for code in invalid {
            let formatter = CurrencyFormatter(currency: code, locale: locale)
            #expect(formatter.code == nil)
            #expect(formatter.string(12.5) == "12" + decimal + "5")
            #expect(formatter.inputSuffix == nil)
            #expect(formatter.settingsDescription == "Unknown")
            #expect(formatter.parse("12" + decimal + "5") == 12.5)
            #expect(SpoolmanFormat.price(12.5, currency: code, locale: locale) == formatter.string(12.5))
        }
        #expect(money("EUR", localeID).string(.nan) == "—")
        #expect(money("EUR", localeID).string(.infinity) == "—")
    }

    @Test func parsesDecimalAndGroupingByLocale() {
        let us = money("USD", "en_US")
        #expect(us.parse("12.50") == 12.5)
        #expect(us.parse("1,234.50") == 1234.5)
        #expect(us.parse("1,234") == 1234)
        #expect(us.parse("$1,234.50") == 1234.5)
        #expect(us.parse("19.99 USD") == 19.99)
        #expect(us.parse("12,5") == 12.5)

        let de = money("EUR", "de_DE")
        #expect(de.parse("12,50") == 12.5)
        #expect(de.parse("1.234,50") == 1234.5)
        #expect(de.parse("1.234") == 1234)
        #expect(de.parse("12,50 €") == 12.5)
        #expect(de.parse("EUR 8") == 8)
        #expect(de.parse("12.5") == 12.5)
        #expect(de.parse(",75") == 0.75)
        #expect(de.parse("0,500") == 0.5)
        #expect(us.parse("0,500") == 0.5)

        let ja = money("JPY", "ja_JP")
        #expect(ja.parse("1,500") == 1500)
        #expect(ja.parse("¥1,500") == 1500)
        #expect(ja.parse("１２３４") == 1234)

        let ar = money("EUR", "ar_EG")
        #expect(ar.parse("١٬٢٣٤٫٥") == 1234.5)
    }

    @Test(arguments: ["en_US", "de_DE", "ja_JP", "fr_CH"])
    func inputRoundTrips(localeID: String) throws {
        let formatter = money("CHF", localeID)
        let grouping = try #require(formatter.locale.groupingSeparator)
        let decimal = try #require(formatter.locale.decimalSeparator)
        #expect(formatter.parse("1" + grouping + "234" + decimal + "25") == 1234.25)
        for value in [0.0, 0.5, 12.345, 1000.0, 123456.78] {
            let input = formatter.input(value)
            #expect(formatter.parse(input) == value, "\(localeID): \(input)")
        }
        #expect(formatter.input(nil) == "")
        #expect(formatter.parse(formatter.inputPlaceholder) == 0)
    }

    @Test func parsesSwissGrouping() throws {
        for id in ["fr_CH", "de_CH"] {
            let formatter = money("CHF", id)
            let decimal = try #require(formatter.locale.decimalSeparator)
            var grouping = try #require(formatter.locale.groupingSeparator)
            #expect(formatter.parse("CHF 1" + grouping + "234" + decimal + "50") == 1234.5)
            // Both apostrophe characters are used in Swiss prices.
            if grouping == "’" { grouping = "'" }
            #expect(formatter.parse("1" + grouping + "234" + decimal + "50") == 1234.5)
        }
    }

    @Test func rejectsInvalidPrices() {
        let de = money("EUR", "de_DE")
        let invalid = [
            "", "   ", "free", "€", "-", ".", ",", "12abc", "12 g", "1e3", "0x10",
            "nan", "inf", "1,2,3", "12.34.5", "1.2345.678,7", "$12", "12 USD", "--3", "€- -3"
        ]
        for text in invalid {
            #expect(de.parse(text) == nil, "accepted: \(text)")
        }
        #expect(de.parse("-3,5") == -3.5)
        #expect(de.parse("-€3,50") == -3.5)
        #expect(de.parse("€-3,50") == -3.5)
    }

    @Test func draftsUseLocaleAwarePrices() throws {
        let context = PriceInputContext(currency: "EUR", locale: Locale(identifier: "de_DE"))
        var filament = FilamentDraft()
        filament.name = "PLA"
        filament.price = "24,90 €"
        filament.priceContext = context
        #expect(try filament.request(vendorID: nil).price == 24.9)

        var spool = SpoolDraft(filament: .existing(2))
        spool.price = "1.024,50"
        spool.priceContext = context
        #expect(try spool.request(filamentID: 2).price == 1024.5)

        spool.price = "-2"
        #expect(spool.problems() == ["Price can't be below 0."])
        spool.price = "free"
        #expect(spool.problems() == ["Price is not a number."])
        spool.price = "  "
        #expect(try spool.request(filamentID: 2).price == nil)
    }

    @Test func editsLocalizedPricesWithoutChangingUntouchedOnes() throws {
        let context = PriceInputContext(currency: "EUR", locale: Locale(identifier: "de_DE"))
        let original = Spool(id: 5, filament: Filament(id: 2, weight: 1000), price: 12.3456,
                             remainingWeight: 1000, initialWeight: 1000)
        var draft = SpoolEditDraft(original)
        draft.priceContext = context
        draft.price = context.formatter.input(original.price)
        #expect(draft.price == "12,3456")
        #expect(try draft.patch().price == .unchanged)

        draft.price = "15,25"
        #expect(try draft.patch().price == .set(15.25))
        draft.price = ""
        #expect(try draft.patch().price == .clear)
    }

    @Test func derivesPricePerKilogramAndRemainingValue() {
        let filament = Filament(id: 2, price: 20, weight: 500)
        #expect(PriceMath.perKilogram(filament) == 40)

        var spool = Spool(id: 5, filament: filament, remainingWeight: 250, initialWeight: 500)
        #expect(PriceMath.remainingValue(spool) == 10)
        spool.price = 30
        #expect(PriceMath.remainingValue(spool) == 15)
        spool.price = 0
        #expect(PriceMath.remainingValue(spool) == 0)
        spool.remainingWeight = nil
        #expect(PriceMath.remainingValue(spool) == nil)

        let unknown = Filament(id: 3, price: 20, weight: nil)
        #expect(PriceMath.perKilogram(unknown) == nil)
        let free = Spool(id: 6, filament: Filament(id: 4, weight: 1000), remainingWeight: 100)
        #expect(PriceMath.remainingValue(free) == nil)
    }

    @Test func clientResolvesSettingsAndFallsBack() async throws {
        let reply = CurrencyReply(try CurrencyReply.currency(" eur "))
        let stub = StubServer { _ in reply.get() }
        let client = stub.client()
        #expect(try await client.resolvedCurrency() == "EUR")
        #expect(stub.requests.last?.target == "/api/v1/setting/currency")

        reply.set(try CurrencyReply.currency("ZZZ"))
        #expect(try await client.resolvedCurrency() == nil)
        reply.set(try CurrencyReply.currency(""))
        #expect(try await client.resolvedCurrency() == nil)
        reply.set(.json(200, #"{"value":"null","is_set":false,"type":"string"}"#))
        #expect(try await client.resolvedCurrency() == nil)
        reply.set(.json(200, #"{"is_set":false,"type":"string"}"#))
        #expect(try await client.resolvedCurrency() == nil)
        reply.set(.json(200, #"{"value":null}"#))
        #expect(try await client.resolvedCurrency() == nil)
        reply.set(.json(404, #"{"message":"No such setting"}"#))
        #expect(try await client.resolvedCurrency() == nil)

        reply.set(.fail(.notConnectedToInternet))
        await #expect(throws: SpoolmanError.self) {
            try await client.resolvedCurrency()
        }
        reply.set(.json(500, #"{"message":"failed"}"#))
        await #expect(throws: SpoolmanError.self) {
            try await client.resolvedCurrency()
        }
    }

    @MainActor @Test func keepsEachServersCurrencyAcrossSwitchesAndRestarts() async throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("currency-" + UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let file = directory.appendingPathComponent("currencies.json")

        let euroReply = CurrencyReply(try CurrencyReply.currency("EUR"))
        let yenReply = CurrencyReply(try CurrencyReply.currency("JPY"))
        let euroStub = StubServer { _ in euroReply.get() }
        let yenStub = StubServer { _ in yenReply.get() }
        let euroClient = euroStub.client()
        let yenClient = yenStub.client()
        let euro = SavedServer(name: "Euro", address: euroClient.address)
        let yen = SavedServer(name: "Yen", address: yenClient.address)
        let unseen = SavedServer(name: "New", address: try ServerAddress("https://new.example.com"))
        let de = Locale(identifier: "de_DE")

        let store = ServerCurrencyStore(fileURL: file)
        store.set(try await euroClient.resolvedCurrency(), for: euro)
        store.set(try await yenClient.resolvedCurrency(), for: yen)

        let euroText = store.formatter(for: euro, locale: de).string(1200)
        let yenText = store.formatter(for: yen, locale: de).string(1200)
        #expect(euroText == CurrencyFormatter(currency: "EUR", locale: de).string(1200))
        #expect(yenText == CurrencyFormatter(currency: "JPY", locale: de).string(1200))
        #expect(euroText != yenText)
        #expect(!yenText.contains("€"))
        #expect(store.formatter(for: unseen, locale: de).code == nil)

        let restored = ServerCurrencyStore(fileURL: file)
        #expect(restored.currency(for: euro) == "EUR")
        #expect(restored.currency(for: yen) == "JPY")

        euroReply.set(try CurrencyReply.currency("invalid"))
        let invalid = try await euroClient.resolvedCurrency()
        restored.set(invalid, for: euro)
        #expect(restored.currency(for: euro) == nil)
        #expect(restored.currency(for: yen) == "JPY")

        // The same saved server pointed at another address does not inherit the old currency.
        var moved = yen
        moved.address = unseen.address
        #expect(restored.currency(for: moved) == nil)

        restored.prune(keeping: [euro, moved])
        #expect(restored.currency(for: yen) == nil)
        restored.prune(keeping: [moved])
        let final = ServerCurrencyStore(fileURL: file)
        #expect(final.currency(for: euro) == nil)
        #expect(final.currency(for: unseen) == nil)
    }

    @MainActor @Test func unreadableCacheStartsEmpty() throws {
        let file = FileManager.default.temporaryDirectory
            .appendingPathComponent("currency-" + UUID().uuidString + ".json")
        defer { try? FileManager.default.removeItem(at: file) }
        try Data("not json".utf8).write(to: file)
        let store = ServerCurrencyStore(fileURL: file)
        let server = SavedServer(name: "Test", address: try ServerAddress("https://spoolman.example.com"))
        #expect(store.currency(for: server) == nil)
        for id in locales {
            #expect(store.formatter(for: server, locale: Locale(identifier: id)).code == nil)
        }
    }
}
