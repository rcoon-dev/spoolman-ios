// Spoolman for iOS. Copyright (c) 2026 Shikkie. Personal use and modification allowed;
// no redistribution of modified versions; revenue-generating use needs a license. See LICENSE.

import Foundation

/// How a form reads its price: in the server's currency and the device's locale.
public struct PriceInputContext: Equatable, Sendable {
    public var currency: String?
    public var locale: Locale

    public init(currency: String? = nil, locale: Locale = .autoupdatingCurrent) {
        self.currency = currency
        self.locale = locale
    }

    public var formatter: CurrencyFormatter {
        CurrencyFormatter(currency: currency, locale: locale)
    }

    /// Nil when blank; adds a problem when the text is not a valid price.
    func read(_ text: String, problems: inout [String]) -> Double? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        guard let value = formatter.parse(trimmed) else {
            problems.append("Price is not a number.")
            return nil
        }
        if value < 0 {
            problems.append("Price can't be below 0.")
            return nil
        }
        return value
    }
}
