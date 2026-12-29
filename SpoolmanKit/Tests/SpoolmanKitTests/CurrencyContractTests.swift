// Spoolman for iOS. Copyright (c) 2026 Shikkie. Personal use and modification allowed;
// no redistribution of modified versions; revenue-generating use needs a license. See LICENSE.

import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
import Testing
@testable import SpoolmanKit

// Part of the serialized ContractTests suite: the currency is a global server setting.
extension ContractTests {
    /// POST /setting/currency takes the stored JSON value, itself encoded as a JSON string.
    /// Nil resets the setting to Spoolman's default.
    private func setContractCurrency(_ code: String?) async throws -> SettingResponse {
        let address = try ServerAddress(Contract.url ?? "")
        var request = URLRequest(url: address.url(["setting", "currency"]))
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        if let code {
            let stored = String(decoding: try JSONEncoder().encode(code), as: UTF8.self)
            request.httpBody = try JSONEncoder().encode(stored)
        } else {
            request.httpBody = try JSONEncoder().encode("")
        }
        let (data, response) = try await URLSession.shared.data(for: request)
        let http = try #require(response as? HTTPURLResponse)
        #expect(http.statusCode == 200)
        return try JSONDecoder().decode(SettingResponse.self, from: data)
    }

    @Test func readsCurrencySetOnServer() async throws {
        let client = try Contract.client()
        do {
            _ = try await setContractCurrency("USD")
            #expect(try await client.resolvedCurrency() == "USD")

            let changed = try await setContractCurrency("EUR")
            #expect(changed.value == "\"EUR\"")
            #expect(changed.isSet)
            #expect(changed.type == "string")
            #expect(CurrencyFormatter.resolve(changed) == "EUR")
            #expect(try await client.currency() == "EUR")
            #expect(try await client.resolvedCurrency() == "EUR")

            _ = try await setContractCurrency(" jpy ")
            #expect(try await client.resolvedCurrency() == "JPY")

            let filament = try await client.createFilament(FilamentCreate(
                name: "Currency \(Contract.tag())", price: 24, density: 1.24, diameter: 1.75, weight: 1000))
            let saved = try await client.filament(filament.id)
            #expect(saved.price == 24)
            let code = try await client.resolvedCurrency()
            let money = CurrencyFormatter(currency: code, locale: Locale(identifier: "ja_JP"))
            #expect(money.code == "JPY")
            #expect(money.string(saved.price ?? 0) == CurrencyFormatter(
                currency: "JPY", locale: Locale(identifier: "ja_JP")).string(24))

            _ = try await setContractCurrency("credits")
            #expect(try await client.resolvedCurrency() == nil)

            let reset = try await setContractCurrency(nil)
            #expect(!reset.isSet)
            #expect(try await client.resolvedCurrency() == "EUR")
        } catch {
            _ = try? await setContractCurrency(nil)
            throw error
        }
    }
}
