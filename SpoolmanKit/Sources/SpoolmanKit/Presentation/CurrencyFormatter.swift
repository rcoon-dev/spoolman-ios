// Spoolman for iOS. Copyright (c) 2026 Shikkie. Personal use and modification allowed;
// no redistribution of modified versions; revenue-generating use needs a license. See LICENSE.

import Foundation

/// Prices in one server's currency, shown and read in the device's locale.
///
/// When the server's code is missing or is not an ISO 4217 code, amounts are plain localized
/// numbers. The formatter never substitutes the device's currency or another server's currency.
public struct CurrencyFormatter: Equatable, Sendable {
    /// The normalized ISO 4217 code, or nil for the fallback.
    public let code: String?
    public let locale: Locale

    public init(currency: String?, locale: Locale = .autoupdatingCurrent) {
        self.code = Self.normalize(currency)
        self.locale = locale
    }

    private static let knownCodes: Set<String> = {
        var result = Set<String>()
        for currency in Locale.Currency.isoCurrencies {
            result.insert(currency.identifier.uppercased())
        }
        return result
    }()

    /// `" eur "` becomes `"EUR"`. Nil when missing or not a known three-letter code.
    public static func normalize(_ currency: String?) -> String? {
        guard let currency else { return nil }
        let trimmed = currency.trimmingCharacters(in: .whitespacesAndNewlines)
        let bytes = Array(trimmed.utf8)
        guard bytes.count == 3 else { return nil }
        for byte in bytes {
            let upper = byte >= 65 && byte <= 90
            let lower = byte >= 97 && byte <= 122
            if !upper && !lower { return nil }
        }
        let code = trimmed.uppercased()
        // XXX means "no currency"; XTS is reserved for testing.
        if code == "XXX" || code == "XTS" { return nil }
        return knownCodes.contains(code) ? code : nil
    }

    /// Decodes Spoolman's setting, whose `value` is itself a JSON-encoded string.
    public static func resolve(_ setting: SettingResponse) -> String? {
        guard case .string(let text)? = setting.json else { return nil }
        return normalize(text)
    }

    public func string(_ value: Double) -> String {
        guard value.isFinite else { return "—" }
        guard let decimal = Self.decimal(value) else {
            let number = String(value)
            if let code { return number + " " + code }
            return number
        }
        if let code {
            let style = Decimal.FormatStyle.Currency(code: code, locale: locale)
            return decimal.formatted(style)
        }
        let style = Decimal.FormatStyle.number
            .locale(locale)
            .precision(.fractionLength(0...3))
        return decimal.formatted(style)
    }

    public func perKilogram(_ value: Double) -> String {
        string(value) + "/kg"
    }

    /// The localized currency symbol, or the code when the formatter has no other symbol.
    public var symbol: String? {
        guard let code else { return nil }
        let formatter = NumberFormatter()
        formatter.numberStyle = .currency
        formatter.locale = locale
        formatter.currencyCode = code
        let raw = Self.removeDirectionMarks(formatter.currencySymbol ?? "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return raw.isEmpty ? code : raw
    }

    /// The suffix beside a price field: `€ EUR`, or `CHF` when the symbol is the code.
    public var inputSuffix: String? {
        guard let code else { return nil }
        guard let symbol, symbol != code else { return code }
        return symbol + " " + code
    }

    /// The currency as Settings describes it.
    public var settingsDescription: String {
        guard let code else { return "Unknown" }
        if let name = locale.localizedString(forCurrencyCode: code), !name.isEmpty {
            return code + " · " + name
        }
        return code
    }

    /// An amount for editing: the locale's decimal mark, no grouping and no currency symbol.
    public func input(_ value: Double?) -> String {
        guard let value, value.isFinite else { return "" }
        guard let decimal = Self.decimal(value) else { return String(value) }
        let style = Decimal.FormatStyle.number
            .locale(locale)
            .grouping(.never)
            .precision(.fractionLength(0...20))
        return decimal.formatted(style)
    }

    /// The empty field's hint, for example `0.00` or `0,00`.
    public var inputPlaceholder: String {
        let digits: Int
        if let code {
            let formatter = NumberFormatter()
            formatter.numberStyle = .currency
            formatter.locale = locale
            formatter.currencyCode = code
            digits = formatter.maximumFractionDigits
        } else {
            digits = 2
        }
        let style = Decimal.FormatStyle.number
            .locale(locale)
            .grouping(.never)
            .precision(.fractionLength(digits))
        return Decimal(0).formatted(style)
    }

    /// Reads a price typed or pasted by the user. Accepts this currency's code or symbol before
    /// or after the amount, localized digits, and the locale's grouping separators.
    ///
    /// A single `.` or `,` that cannot be a grouping separator is still read as a decimal mark,
    /// so keyboards that only offer one of them keep working. When the mark is ambiguous, the
    /// locale decides: in en_US `1,234` is 1234, in de_DE `1,234` is 1.234.
    public func parse(_ text: String) -> Double? {
        var cleaned = Self.removeDirectionMarks(text)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleaned.isEmpty else { return nil }

        var negative = false
        var signed = false
        func takeSign(_ value: inout String) -> Bool {
            guard let first = value.first else { return true }
            if first == "-" || first == "−" || first == "+" {
                if signed { return false }
                signed = true
                negative = first != "+"
                value.removeFirst()
                value = value.trimmingCharacters(in: .whitespacesAndNewlines)
            }
            return true
        }

        guard takeSign(&cleaned) else { return nil }
        cleaned = removingAffix(cleaned)
        // The sign may also follow a leading currency symbol: "€-12".
        guard takeSign(&cleaned) else { return nil }
        guard !cleaned.isEmpty else { return nil }

        let number = Self.canonical(cleaned)
        let decimal = Self.canonical(locale.decimalSeparator ?? ".")
        let grouping = Self.canonical(locale.groupingSeparator ?? ",")
        guard !decimal.isEmpty else { return nil }

        let integerPart: String
        let fractionPart: String
        let pieces = number.components(separatedBy: decimal)
        if pieces.count > 2 { return nil }
        if pieces.count == 2 {
            guard let whole = Self.integer(pieces[0], grouping: grouping),
                  Self.isDigits(pieces[1]) else {
                return parseMixedAlternative(number, decimal: decimal, grouping: grouping, negative: negative)
            }
            integerPart = whole
            fractionPart = pieces[1]
        } else if let whole = Self.integer(number, grouping: grouping),
                  !Self.isLeadingZeroAlternative(number, grouping: grouping) {
            integerPart = whole
            fractionPart = ""
        } else {
            // A keyboard may offer a different decimal mark from the locale.
            var alternative: (String, String)?
            for mark in [".", ","] where mark != decimal {
                let parts = number.components(separatedBy: mark)
                if parts.count == 2, Self.isDigits(parts[0]), Self.isDigits(parts[1]) {
                    alternative = (parts[0], parts[1])
                }
            }
            guard let alternative else { return nil }
            integerPart = alternative.0
            fractionPart = alternative.1
        }
        return Self.value(integer: integerPart, fraction: fractionPart, negative: negative)
    }

    /// A pasted amount using both marks the other way round, such as `1,234.50` in de_DE.
    /// The last mark is unambiguous here because it appears only once.
    private func parseMixedAlternative(_ number: String, decimal: String, grouping: String,
                                       negative: Bool) -> Double? {
        guard (decimal == "." && grouping == ",") || (decimal == "," && grouping == ".") else {
            return nil
        }
        let pieces = number.components(separatedBy: grouping)
        guard pieces.count == 2,
              pieces[0].contains(decimal),
              Self.isDigits(pieces[1]), !pieces[1].isEmpty,
              let whole = Self.integer(pieces[0], grouping: decimal) else { return nil }
        return Self.value(integer: whole, fraction: pieces[1], negative: negative)
    }

    private func removingAffix(_ text: String) -> String {
        guard let code else { return text }
        var labels = [code]
        if let symbol, symbol != code { labels.append(symbol) }
        labels.sort { $0.count > $1.count }

        for label in labels {
            if text.count >= label.count {
                let prefix = String(text.prefix(label.count))
                if prefix.uppercased() == label.uppercased() {
                    return String(text.dropFirst(label.count))
                        .trimmingCharacters(in: .whitespacesAndNewlines)
                }
                let suffix = String(text.suffix(label.count))
                if suffix.uppercased() == label.uppercased() {
                    return String(text.dropLast(label.count))
                        .trimmingCharacters(in: .whitespacesAndNewlines)
                }
            }
        }
        return text
    }

    private static func integer(_ text: String, grouping: String) -> String? {
        if isDigits(text) { return text }
        guard !grouping.isEmpty else { return nil }
        let parts = text.components(separatedBy: grouping)
        guard parts.count > 1, let first = parts.first,
              (1...3).contains(first.count) else { return nil }
        for part in parts {
            if part.isEmpty || !isDigits(part) { return nil }
        }
        let rest = Array(parts.dropFirst())
        let western = rest.allSatisfy { $0.count == 3 }
        var indian = false
        if rest.count > 1, rest.last?.count == 3 {
            indian = rest.dropLast().allSatisfy { $0.count == 2 }
        }
        guard western || indian else { return nil }
        return parts.joined()
    }

    /// `0,500` in en_US is half a unit, not five hundred.
    private static func isLeadingZeroAlternative(_ text: String, grouping: String) -> Bool {
        guard grouping == "." || grouping == "," else { return false }
        return text.hasPrefix("0" + grouping)
    }

    private static func value(integer: String, fraction: String, negative: Bool) -> Double? {
        guard !integer.isEmpty || !fraction.isEmpty else { return nil }
        var text = integer.isEmpty ? "0" : integer
        if !fraction.isEmpty { text += "." + fraction }
        if negative { text = "-" + text }
        guard let value = Double(text), value.isFinite else { return nil }
        return value
    }

    private static func isDigits(_ text: String) -> Bool {
        text.utf8.allSatisfy { $0 >= 48 && $0 <= 57 }
    }

    private static func canonical(_ text: String) -> String {
        var result = ""
        for scalar in text.unicodeScalars {
            if scalar.properties.generalCategory == .decimalNumber,
               let numeric = scalar.properties.numericValue {
                result += String(Int(numeric))
            } else if CharacterSet.whitespaces.contains(scalar) {
                result += " "
            } else if scalar == "'" || scalar == "’" || scalar == "‘" || scalar == "ʼ" {
                result += "'"
            } else {
                result.unicodeScalars.append(scalar)
            }
        }
        return result
    }

    private static func removeDirectionMarks(_ text: String) -> String {
        var result = String.UnicodeScalarView()
        for scalar in text.unicodeScalars {
            switch scalar.value {
            case 0x061C, 0x200E, 0x200F, 0x202A...0x202E, 0x2066...0x2069:
                continue
            default:
                result.append(scalar)
            }
        }
        return String(result)
    }

    private static func decimal(_ value: Double) -> Decimal? {
        Decimal(string: String(value), locale: Locale(identifier: "en_US_POSIX"))
    }
}

/// Derived amounts for a filament or a spool.
public enum PriceMath {
    /// The filament's price for 1000 g of filament.
    public static func perKilogram(_ filament: Filament) -> Double? {
        guard let price = filament.price, price.isFinite,
              let weight = filament.weight, weight.isFinite, weight > 0 else { return nil }
        let result = price / weight * 1000
        return result.isFinite ? result : nil
    }

    /// What is left of the spool. The spool's own price wins over the filament's.
    public static func remainingValue(_ spool: Spool) -> Double? {
        guard let remaining = spool.remainingWeight, remaining.isFinite,
              remaining >= 0 else { return nil }
        let result: Double
        if let price = spool.price {
            guard let initial = spool.effectiveInitialWeight, initial.isFinite, initial > 0 else {
                return nil
            }
            result = price * remaining / initial
        } else if let price = spool.filament.price {
            let weight = spool.filament.weight ?? spool.effectiveInitialWeight
            guard let weight, weight.isFinite, weight > 0 else { return nil }
            result = price * remaining / weight
        } else {
            return nil
        }
        guard result.isFinite else { return nil }
        if let price = spool.price ?? spool.filament.price, price >= 0 {
            return min(result, price)
        }
        return result
    }
}

extension SpoolmanClient {
    /// `GET /setting/currency`: the server's ISO 4217 code, or nil when the setting is missing
    /// or invalid. Connection and server failures still throw, so the caller can keep the last
    /// currency it read from this same server.
    public func resolvedCurrency() async throws -> String? {
        do {
            let setting: CurrencySetting = try await get(["setting", "currency"])
            guard let value = setting.value else { return nil }
            return CurrencyFormatter.normalize(CurrencyFormatter.decodeSettingValue(value))
        } catch SpoolmanError.notFound {
            return nil
        } catch SpoolmanError.decoding {
            return nil
        }
    }
}

private struct CurrencySetting: Decodable {
    let value: String?

    enum CodingKeys: String, CodingKey {
        case value
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        value = try? container.decodeIfPresent(String.self, forKey: .value)
    }
}

extension CurrencyFormatter {
    static func decodeSettingValue(_ value: String) -> String? {
        guard let data = value.data(using: .utf8),
              let decoded = try? JSONDecoder().decode(JSONValue.self, from: data),
              case .string(let text) = decoded else { return nil }
        return text
    }
}
