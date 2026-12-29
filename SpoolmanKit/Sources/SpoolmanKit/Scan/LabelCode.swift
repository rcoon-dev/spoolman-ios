// Spoolman for iOS. Copyright (c) 2026 Shikkie. Personal use and modification allowed;
// no redistribution of modified versions; revenue-generating use needs a license. See LICENSE.

import Foundation

/// What a scanned code points at.
public enum ScanTarget: Hashable, Sendable {
    case spool(Int)
    case filament(Int)

    public var id: Int {
        switch self {
        case .spool(let id), .filament(let id): return id
        }
    }

    public var noun: String {
        switch self {
        case .spool: return "spool"
        case .filament: return "filament"
        }
    }
}

/// Where a Spoolman label's URL points: the host it names and the base path in front of
/// `/spool/show/<id>` or `/filament/show/<id>`.
public struct LabelLocation: Hashable, Sendable {
    public var scheme: String
    public var host: String
    public var port: Int?
    /// Base path without a trailing slash, e.g. `/spoolman`, or empty.
    public var basePath: String

    public init(scheme: String, host: String, port: Int?, basePath: String) {
        self.scheme = scheme
        self.host = host
        self.port = port
        self.basePath = basePath
    }

    /// `host[:port][/base]`, for messages.
    public var display: String {
        var text = host
        if let port { text += ":\(port)" }
        return text + basePath
    }
}

/// A product barcode (EAN, UPC, GTIN) read from a filament box.
public struct ProductBarcode: Hashable, Sendable {
    /// The digits as scanned, without spaces or hyphens.
    public var digits: String
    /// Whether the last digit matches the GS1 check digit.
    public var checkDigitValid: Bool

    public init(digits: String, checkDigitValid: Bool) {
        self.digits = digits
        self.checkDigitValid = checkDigitValid
    }
}

/// A scanned QR code or barcode, classified.
public enum ScannedCode: Hashable, Sendable {
    /// `WEB+SPOOLMAN:S-<id>` / `F-<id>`, or a `/spool/show/<id>` / `/filament/show/<id>` URL.
    /// `location` is nil for the `WEB+SPOOLMAN` scheme, which names no server.
    case label(ScanTarget, location: LabelLocation?)
    /// A numeric product barcode of 8, 12, 13 or 14 digits.
    case product(ProductBarcode)
    /// Anything else.
    case unknown(String)

    public var target: ScanTarget? {
        if case .label(let target, _) = self { return target }
        return nil
    }
}

/// Reads the payloads Spoolman prints on labels, and product barcodes.
///
/// Spoolman 0.27.1 prints, from its classic client, `WEB+SPOOLMAN:S-<id>` or
/// `<base_url>/spool/show/<id>` on spool labels. Its new client (client_v2) also prints
/// `WEB+SPOOLMAN:F-<id>` and `<base_url>/filament/show/<id>` on filament labels, and can print a
/// custom template. `base_url` is the setting of that name, or the browser's origin, and may
/// include a base path. The new client's scanner accepts any path in front of
/// `/(spool|filament)/show/<id>`, an optional trailing slash, and ignores case; this parser does
/// the same, and also ignores a query or fragment.
public enum LabelCode {
    /// Classifies a scanned payload.
    public static func parse(_ payload: String) -> ScannedCode {
        let text = payload.trimmingCharacters(in: .whitespacesAndNewlines)
        if let target = schemeTarget(text) {
            return .label(target, location: nil)
        }
        if let (target, location) = urlTarget(text) {
            return .label(target, location: location)
        }
        if let barcode = ProductBarcode.parse(text) {
            return .product(barcode)
        }
        return .unknown(text)
    }

    /// `WEB+SPOOLMAN:S-<id>` or `WEB+SPOOLMAN:F-<id>`, case-insensitive.
    static func schemeTarget(_ text: String) -> ScanTarget? {
        let lower = text.lowercased()
        let prefix = "web+spoolman:"
        guard lower.hasPrefix(prefix) else { return nil }
        let rest = lower.dropFirst(prefix.count)
        guard rest.count >= 3 else { return nil }
        let kind = rest.first!
        guard rest.dropFirst().first == "-" else { return nil }
        guard let id = positiveID(String(rest.dropFirst(2))) else { return nil }
        switch kind {
        case "s": return .spool(id)
        case "f": return .filament(id)
        default: return nil
        }
    }

    /// `http(s)://host[:port][/base…]/(spool|filament)/show/<id>[/]`.
    static func urlTarget(_ text: String) -> (ScanTarget, LabelLocation)? {
        guard let components = URLComponents(string: text) else { return nil }
        guard let scheme = components.scheme?.lowercased(), scheme == "http" || scheme == "https" else {
            return nil
        }
        guard let host = components.host, !host.isEmpty else { return nil }
        var segments = components.path.split(separator: "/", omittingEmptySubsequences: true).map(String.init)
        guard segments.count >= 3 else { return nil }
        let idText = segments.removeLast()
        guard segments.removeLast().lowercased() == "show" else { return nil }
        let kind = segments.removeLast().lowercased()
        guard let id = positiveID(idText) else { return nil }
        let target: ScanTarget
        switch kind {
        case "spool": target = .spool(id)
        case "filament": target = .filament(id)
        default: return nil
        }
        let basePath = segments.isEmpty ? "" : "/" + segments.joined(separator: "/")
        let location = LabelLocation(scheme: scheme, host: host.lowercased(), port: components.port,
                                     basePath: basePath)
        return (target, location)
    }

    /// A decimal ID above zero that fits in `Int`.
    static func positiveID(_ text: String) -> Int? {
        guard !text.isEmpty, text.count <= 18 else { return nil }
        guard text.allSatisfy({ $0.isASCII && $0.isNumber }) else { return nil }
        guard let id = Int(text), id > 0 else { return nil }
        return id
    }

    /// Whether a label URL names a different server than `server`.
    ///
    /// The host and base path must match. The port is compared only when the label spells one
    /// out, because the app fills in Spoolman's default port for a bare host while a browser
    /// origin leaves out 80 or 443. The scheme is not compared: a reverse proxy may serve HTTPS
    /// while the label was printed with HTTP, or the other way round.
    ///
    /// A label printed with a public `base_url` that differs from the address saved in the app
    /// also counts as different; the app then asks before looking the ID up, since IDs are only
    /// unique within one server.
    public static func isDifferentServer(_ location: LabelLocation, than server: ServerAddress) -> Bool {
        let url = server.baseURL
        let serverHost = (url.host ?? "").lowercased()
        if location.host != serverHost { return true }
        if let port = location.port, port != effectivePort(scheme: url.scheme, port: url.port) {
            return true
        }
        return normalizedPath(location.basePath) != normalizedPath(url.path)
    }

    static func effectivePort(scheme: String?, port: Int?) -> Int? {
        if let port { return port }
        switch scheme?.lowercased() {
        case "http": return 80
        case "https": return 443
        default: return nil
        }
    }

    static func normalizedPath(_ path: String) -> String {
        var value = path.removingPercentEncoding ?? path
        while value.hasSuffix("/") { value.removeLast() }
        return value
    }
}

extension ProductBarcode {
    /// A product barcode: 8, 12, 13 or 14 digits, ignoring spaces and hyphens. Nil otherwise.
    public static func parse(_ text: String) -> ProductBarcode? {
        let digits = compact(text)
        guard [8, 12, 13, 14].contains(digits.count) else { return nil }
        guard digits.allSatisfy({ $0.isASCII && $0.isNumber }) else { return nil }
        return ProductBarcode(digits: digits, checkDigitValid: hasValidCheckDigit(digits))
    }

    /// Removes spaces and hyphens, and trims.
    public static func compact(_ text: String) -> String {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.filter { !$0.isWhitespace && $0 != "-" && $0 != "\u{2010}" && $0 != "\u{2011}" }
    }

    /// GS1 check digit: from the right, the digits before the check digit alternate weights
    /// 3, 1, 3, 1…; the check digit makes the total a multiple of 10.
    public static func hasValidCheckDigit(_ digits: String) -> Bool {
        let values = digits.compactMap { $0.wholeNumberValue }
        guard values.count == digits.count, values.count >= 2 else { return false }
        var sum = 0
        for (offset, value) in values.dropLast().reversed().enumerated() {
            sum += offset % 2 == 0 ? value * 3 : value
        }
        let check = (10 - sum % 10) % 10
        return check == values[values.count - 1]
    }

    /// The 14-digit GTIN form, padded with leading zeros, so UPC-A `036000291452` and EAN-13
    /// `0036000291452` compare equal. Nil when the text isn't all digits.
    public static func gtin14(_ text: String) -> String? {
        let digits = compact(text)
        guard !digits.isEmpty, digits.count <= 14 else { return nil }
        guard digits.allSatisfy({ $0.isASCII && $0.isNumber }) else { return nil }
        return String(repeating: "0", count: 14 - digits.count) + digits
    }
}
