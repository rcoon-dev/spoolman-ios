// Spoolman for iOS. Copyright (c) 2026 Shikkie. Personal use and modification allowed;
// no redistribution of modified versions; revenue-generating use needs a license. See LICENSE.

import SwiftUI
import SpoolmanKit

/// A price field labelled with the current server's currency.
struct PriceField: View {
    let title: String
    @Binding var text: String
    @Environment(ServerConnection.self) private var connection

    init(_ title: String, text: Binding<String>) {
        self.title = title
        self._text = text
    }

    var body: some View {
        let money = connection.money
        DecimalField(title, text: $text, suffix: money.inputSuffix,
                     placeholder: money.inputPlaceholder)
            .accessibilityHint(hint(money))
    }

    private func hint(_ money: CurrencyFormatter) -> String {
        if let code = money.code { return "Price in " + code }
        return "The server's currency is unknown."
    }
}

/// The filament's price per kilogram.
struct FilamentPricePerKilogramRow: View {
    let filament: Filament
    @Environment(ServerConnection.self) private var connection

    var body: some View {
        if let value = PriceMath.perKilogram(filament) {
            LabeledContent("Price per kg", value: connection.money.perKilogram(value))
        }
    }
}

/// The value of the filament still on the spool.
struct RemainingValueRow: View {
    let spool: Spool
    @Environment(ServerConnection.self) private var connection

    var body: some View {
        if let value = PriceMath.remainingValue(spool) {
            LabeledContent("Remaining value", value: connection.price(value))
        }
    }
}

extension ServerConnection {
    var priceContext: PriceInputContext {
        PriceInputContext(currency: currency)
    }
}
