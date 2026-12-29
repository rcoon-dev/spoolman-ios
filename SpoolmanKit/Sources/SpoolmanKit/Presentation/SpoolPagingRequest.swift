// Spoolman for iOS. Copyright (c) 2026 Shikkie. Personal use and modification allowed;
// no redistribution of modified versions; revenue-generating use needs a license. See LICENSE.

import Foundation

/// A single page request for the spool list. Spoolman 0.27.1 reads `limit`, `offset` and
/// `sort` (`field:direction,...`) and returns the filtered total in `X-Total-Count`.
public struct SpoolPagingRequest: Equatable, Sendable {
    public var query: SpoolQuery
    /// Replaces the plain material filter: exact values, including the empty value.
    var materialFilter: String?
    var locationFilter: String?
    /// False when some filter could not be expressed on the server and is applied on the device.
    public internal(set) var isExact = true

    public init(query: SpoolQuery, isExact: Bool = true) {
        self.query = query
        self.isExact = isExact
    }

    var items: [URLQueryItem] {
        var result = query.items
        if let materialFilter {
            result.removeAll { $0.name == "filament.material" }
            result.append(URLQueryItem(name: "filament.material", value: materialFilter))
        }
        if let locationFilter {
            result.removeAll { $0.name == "location" }
            result.append(URLQueryItem(name: "location", value: locationFilter))
        }
        return result
    }

    /// The first page of everything, which tells a small server from a large one.
    public static func probe(pageSize: Int) -> SpoolPagingRequest {
        var query = SpoolQuery(allowArchived: true, sort: "id:desc")
        query.limit = pageSize
        query.offset = 0
        return SpoolPagingRequest(query: query)
    }

    /// Builds a sorted, filtered request. `materials` and `vendors` are Spoolman's catalogs:
    /// quoted filters are case-sensitive on the server, while the app matches materials and
    /// vendors without regard to case.
    public static func make(filter: SpoolFilter, pageSize: Int, offset: Int = 0,
                            materials: [String] = [], vendors: [Vendor] = []) -> SpoolPagingRequest {
        var query = SpoolQuery(allowArchived: filter.showArchived, sort: filter.sort.serverSort)
        query.limit = max(1, pageSize)
        query.offset = max(0, offset)
        var result = SpoolPagingRequest(query: query)

        if let material = filter.material {
            if material.isEmpty {
                result.materialFilter = ""
            } else {
                var values = Array(Set(materials.filter {
                    $0.caseInsensitiveCompare(material) == .orderedSame
                } + [material])).sorted()
                values = values.filter { !$0.isEmpty }
                if let quoted = quotedValues(values) {
                    result.materialFilter = quoted
                } else {
                    result.isExact = false
                }
            }
        }

        if let vendor = filter.vendor {
            let ids = vendors.filter {
                $0.name.caseInsensitiveCompare(vendor) == .orderedSame
            }.map(\.id).sorted()
            if ids.isEmpty {
                result.isExact = false
            } else {
                result.query.vendorIDs = ids
            }
        }

        if let location = filter.location {
            if location.isEmpty {
                result.locationFilter = ""
            } else if let quoted = quotedValues([location]) {
                result.locationFilter = quoted
            } else {
                result.isExact = false
            }
        }
        return result
    }

    private static func quotedValues(_ values: [String]) -> String? {
        guard !values.isEmpty, values.allSatisfy({ !$0.contains("\"") }) else { return nil }
        return values.map { "\"\($0)\"" }.joined(separator: ",")
    }
}

extension SpoolSort {
    /// Spoolman's sort field, with the newest spool first whenever values tie.
    public var serverSort: String {
        switch self {
        case .newest: return "id:desc"
        case .lastUsed: return "last_used:desc,id:desc"
        case .leastRemaining: return "remaining_weight:asc,id:desc"
        case .name: return "filament.combined_name:asc,id:desc"
        case .location: return "location:asc,id:desc"
        }
    }

    func sameKey(_ a: Spool, _ b: Spool) -> Bool {
        switch self {
        case .newest: return true
        case .lastUsed: return a.lastUsed == b.lastUsed
        case .leastRemaining: return a.remainingWeight == b.remainingWeight
        case .name: return a.filament.displayName == b.filament.displayName
        case .location: return (a.location ?? "") == (b.location ?? "")
        }
    }
}

extension SpoolmanClient {
    public func spoolPage(_ request: SpoolPagingRequest) async throws -> ListPage<Spool> {
        try await list(["spool"], query: request.items)
    }
}
