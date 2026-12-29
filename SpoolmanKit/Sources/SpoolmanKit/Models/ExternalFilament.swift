// Spoolman for iOS. Copyright (c) 2026 Shikkie. Personal use and modification allowed;
// no redistribution of modified versions; revenue-generating use needs a license. See LICENSE.

import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// A known filament in the server's external catalog (SpoolmanDB by default).
public struct ExternalFilament: Decodable, Hashable, Sendable, Identifiable {
    public var id: String
    public var manufacturer: String
    public var name: String
    public var material: String
    public var density: Double
    public var weight: Double
    public var spoolWeight: Double?
    public var spoolType: String?
    public var diameter: Double
    public var colorHex: String?
    public var colorHexes: [String]?
    public var extruderTemp: Int?
    public var bedTemp: Int?
    public var finish: String?
    public var multiColorDirection: MultiColorDirection?
    public var pattern: String?
    public var translucent: Bool
    public var glow: Bool

    enum CodingKeys: String, CodingKey {
        case id, manufacturer, name, material, density, weight, diameter, finish, pattern, translucent, glow
        case spoolWeight = "spool_weight"
        case spoolType = "spool_type"
        case colorHex = "color_hex"
        case colorHexes = "color_hexes"
        case extruderTemp = "extruder_temp"
        case bedTemp = "bed_temp"
        case multiColorDirection = "multi_color_direction"
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        manufacturer = try c.decodeIfPresent(String.self, forKey: .manufacturer) ?? ""
        name = try c.decodeIfPresent(String.self, forKey: .name) ?? ""
        material = try c.decodeIfPresent(String.self, forKey: .material) ?? ""
        density = try c.decode(Double.self, forKey: .density)
        weight = try c.decode(Double.self, forKey: .weight)
        spoolWeight = try c.decodeIfPresent(Double.self, forKey: .spoolWeight)
        spoolType = try c.decodeIfPresent(String.self, forKey: .spoolType)
        diameter = try c.decode(Double.self, forKey: .diameter)
        colorHex = try c.decodeIfPresent(String.self, forKey: .colorHex)
        colorHexes = try c.decodeIfPresent([String].self, forKey: .colorHexes)
        extruderTemp = try c.decodeIfPresent(Int.self, forKey: .extruderTemp)
        bedTemp = try c.decodeIfPresent(Int.self, forKey: .bedTemp)
        finish = try c.decodeIfPresent(String.self, forKey: .finish)
        multiColorDirection = try c.decodeIfPresent(MultiColorDirection.self, forKey: .multiColorDirection)
        pattern = try c.decodeIfPresent(String.self, forKey: .pattern)
        translucent = try c.decodeIfPresent(Bool.self, forKey: .translucent) ?? false
        glow = try c.decodeIfPresent(Bool.self, forKey: .glow) ?? false
    }

    public var colors: [String] {
        let source: [String]
        if let colorHexes, !colorHexes.isEmpty { source = colorHexes } else { source = [colorHex].compactMap { $0 } }
        return source.compactMap { HexColor.normalize($0) }
    }

    /// For showing the colour with the app's usual swatch. Not a filament stored on the server.
    public var preview: Filament {
        let list = colors
        return Filament(id: 0, name: name, material: material, density: density, diameter: diameter,
                        colorHex: list.count == 1 ? list[0] : nil,
                        multiColorHexes: list.count > 1 ? list.joined(separator: ",") : nil,
                        multiColorDirection: multiColorDirection)
    }

    public var summary: String {
        [material, SpoolmanFormat.diameter(diameter), SpoolmanFormat.weight(weight)]
            .filter { !$0.isEmpty }.joined(separator: " · ")
    }

    /// Catalog attributes Spoolman has no separate filament field for.
    public var details: String {
        var parts: [String] = []
        if let finish = FormNumber.text(finish ?? "") { parts.append(finish.capitalized) }
        if let pattern = FormNumber.text(pattern ?? "") { parts.append(pattern.capitalized) }
        if translucent { parts.append("Translucent") }
        if glow { parts.append("Glow in the dark") }
        if let spoolType = FormNumber.text(spoolType ?? "") { parts.append(spoolType.capitalized + " spool") }
        return parts.joined(separator: " · ")
    }
}

/// Matching and local paging, with the same rules as Spoolman's search endpoint.
public enum ExternalFilamentSearch {
    public static func words(_ query: String) -> [String] {
        query.split(whereSeparator: { $0.isWhitespace }).map(String.init)
    }

    public static func normalized(_ query: String) -> String {
        words(query).joined(separator: " ")
    }

    public static func filter(_ items: [ExternalFilament], query: String) -> [ExternalFilament] {
        let words = words(query).map { $0.lowercased() }
        guard !words.isEmpty else { return [] }
        return items.filter { item in
            let text = "\(item.manufacturer) \(item.name) \(item.material)".lowercased()
            return words.allSatisfy { text.contains($0) }
        }
    }

    public static func page(_ items: [ExternalFilament], query: String, limit: Int = 20,
                            offset: Int = 0) -> ListPage<ExternalFilament> {
        let matches = filter(items, query: query)
        let page = Array(matches.dropFirst(max(0, offset)).prefix(min(100, max(1, limit))))
        return ListPage(items: page, totalCount: matches.count)
    }
}

/// The external catalog is off, still syncing, or not offered by this server.
public struct ExternalCatalogUnavailable: Error, Equatable, Sendable, LocalizedError {
    public var message: String
    public var errorDescription: String? { message }

    public init(message: String = ExternalCatalogUnavailable.standard) {
        self.message = message
    }

    public static let standard =
        "The external filament catalog is unavailable on this server. It may be disabled or still syncing. Try again, or go back and enter the filament yourself."
}

extension SpoolmanClient {
    /// `GET /external/filament`: the whole catalog. Prefer searching; the public catalog is large.
    public func externalFilaments() async throws -> [ExternalFilament] {
        do {
            // As with the materials probe, a missing catalog gives a 500 on a closed connection.
            var full = request("GET", ["external", "filament"])
            full.setValue("close", forHTTPHeaderField: "Connection")
            let (data, _) = try await perform(full)
            return try decode([ExternalFilament].self, from: data)
        } catch {
            throw Self.externalError(error)
        }
    }

    /// `GET /external/filament/search`. Older servers without search answer 404; those get the
    /// full catalog, filtered here. A blank query returns nothing, as on the server.
    public func searchExternalFilaments(_ query: String, limit: Int = 20,
                                        offset: Int = 0) async throws -> ListPage<ExternalFilament> {
        let query = ExternalFilamentSearch.normalized(query)
        guard !query.isEmpty else { return ListPage(items: [], totalCount: 0) }
        let limit = min(100, max(1, limit))
        let offset = max(0, offset)
        let page: ListPage<ExternalFilament>
        do {
            page = try await list(["external", "filament", "search"], query: [
                URLQueryItem(name: "query", value: query),
                URLQueryItem(name: "limit", value: String(limit)),
                URLQueryItem(name: "offset", value: String(offset))
            ])
        } catch let error as SpoolmanError where Self.isMissingRoute(error) {
            let all = try await externalFilaments()
            return ExternalFilamentSearch.page(all, query: query, limit: limit, offset: offset)
        } catch {
            throw Self.externalError(error)
        }
        // A disabled or not-yet-synced catalog answers search with an empty list, just like a
        // search with no matches. The small materials file tells the two apart.
        if page.items.isEmpty && offset == 0 {
            try await checkExternalCatalog()
        }
        return page
    }

    /// Checks that the server has synced its external catalog, without downloading all filaments.
    public func checkExternalCatalog() async throws {
        struct Material: Decodable { var material: String }
        do {
            var probe = request("GET", ["external", "material"])
            // Spoolman answers with an unhandled 500 when the catalog is missing and closes
            // that connection. Don't leave it for a later save to reuse.
            probe.setValue("close", forHTTPHeaderField: "Connection")
            let (data, _) = try await perform(probe)
            _ = try decode([Material].self, from: data)
        } catch {
            throw Self.externalError(error)
        }
    }

    static func isMissingRoute(_ error: SpoolmanError) -> Bool {
        switch error {
        case .notFound, .notSpoolman: return true
        default: return false
        }
    }

    static func externalError(_ error: Error) -> Error {
        guard let error = error as? SpoolmanError else {
            let mapped = SpoolmanError.from(transport: error)
            return mapped == .cancelled ? SpoolmanError.cancelled : error
        }
        switch error {
        case .notFound, .notSpoolman, .server:
            return ExternalCatalogUnavailable()
        default:
            return error
        }
    }
}
