// Spoolman for iOS. Copyright (c) 2026 Shikkie. Personal use and modification allowed;
// no redistribution of modified versions; revenue-generating use needs a license. See LICENSE.

import Foundation

public enum CatalogItem: Hashable, Sendable, Identifiable {
    case filament(Int)
    case vendor(Int)

    public var id: Self { self }

    public var noun: String {
        switch self {
        case .filament: return "filament"
        case .vendor: return "vendor"
        }
    }

    public var title: String {
        switch self {
        case .filament: return "Filament"
        case .vendor: return "Vendor"
        }
    }
}

/// What refers to a filament or vendor on the server, fetched fresh.
public struct CatalogUsage: Equatable, Sendable {
    public var item: CatalogItem
    /// Filament: every spool, archived ones included. Vendor: every filament of that vendor.
    public var count: Int
    public var archivedCount: Int
    /// A first page of the filament's spools.
    public var spools: [Spool]
    /// The vendor's filaments.
    public var filaments: [Filament]

    public init(item: CatalogItem, count: Int, archivedCount: Int = 0,
                spools: [Spool] = [], filaments: [Filament] = []) {
        self.item = item
        self.count = count
        self.archivedCount = archivedCount
        self.spools = spools
        self.filaments = filaments
    }

    public var blocksDeletion: Bool {
        if case .filament = item { return count > 0 }
        return false
    }

    public var summary: String {
        switch item {
        case .filament:
            if count == 0 { return "No spools use this filament." }
            let total = CatalogCount.text(count, "spool")
            if archivedCount == 0 { return total }
            return "\(total), \(archivedCount) archived"
        case .vendor:
            if count == 0 { return "No filaments use this vendor." }
            return CatalogCount.text(count, "filament")
        }
    }

    /// Shown on the detail screen before the user tries to delete.
    public var deletionNote: String {
        switch item {
        case .filament:
            if count > 0 { return blockedMessage }
            return "No spools use this filament, so it can be deleted."
        case .vendor:
            if count == 0 { return "No filaments use this vendor." }
            let noun = count == 1 ? "1 filament uses" : "\(count) filaments use"
            let rest = count == 1
                ? "The filament and its spools will be kept, with no vendor."
                : "The filaments and their spools will be kept, with no vendor."
            return "\(noun) this vendor. \(rest)"
        }
    }

    public var blockedMessage: String {
        let uses = count == 1 ? "1 spool" : "\(count) spools"
        let pronoun = count == 1 ? "it" : "them"
        var message = "This filament is used by \(uses)"
        if archivedCount > 0 { message += " (\(archivedCount) archived)" }
        message += ". Reassign or delete \(pronoun) before deleting the filament."
        if archivedCount > 0 || count > 0 {
            message += " Archiving a spool does not free its filament."
        }
        return message
    }

    public var confirmationMessage: String {
        switch item {
        case .filament:
            return blocksDeletion ? blockedMessage : "This filament will be permanently deleted. This can't be undone."
        case .vendor:
            if count == 0 {
                return "This vendor will be permanently deleted. This can't be undone."
            }
            return "This vendor will be permanently deleted. \(deletionNote) This can't be undone."
        }
    }
}

public enum CatalogCount {
    public static func text(_ count: Int, _ noun: String) -> String {
        count == 1 ? "1 \(noun)" : "\(count) \(noun)s"
    }
}

public enum CatalogDeleteError: Error, Equatable, Sendable, LocalizedError {
    /// Filament is still used by spools.
    case filamentInUse(CatalogUsage)
    /// Spoolman refused to delete the filament, and the usage check couldn't explain why.
    case filamentRefused
    case vendorRefused(Int?)
    /// The vendor gained or lost filaments after the confirmation was shown.
    case usageChanged(CatalogUsage)
    case other(SpoolmanError)

    public var message: String {
        switch self {
        case .filamentInUse(let usage):
            return usage.blockedMessage
        case .filamentRefused:
            return "Spoolman didn't delete this filament. It may still be used by spools, including archived ones. Refresh and check its spools, then try again."
        case .vendorRefused(let count):
            if let count, count > 0 {
                return "Spoolman didn't delete this vendor because it is used by \(CatalogCount.text(count, "filament")). Reassign those filaments first."
            }
            return "Spoolman didn't delete this vendor. Refresh and check which filaments use it, then try again."
        case .usageChanged(let usage):
            return "The vendor's filaments changed, so it was not deleted. \(usage.deletionNote)"
        case .other(let error):
            return error.userMessage
        }
    }

    public var errorDescription: String? { message }

    public var usage: CatalogUsage? {
        switch self {
        case .filamentInUse(let usage), .usageChanged(let usage): return usage
        default: return nil
        }
    }

    /// Maps a DELETE failure. A proxy's 403 arrives as `needsCredentials` and stays that way.
    public static func map(_ error: Error, item: CatalogItem, usage: CatalogUsage?) -> CatalogDeleteError {
        if let known = error as? CatalogDeleteError { return known }
        let mapped = SpoolmanError.from(transport: error)
        var refused = false
        switch mapped {
        case .refused:
            refused = true
        case .server(let status, _):
            if case .vendor = item, status == 409 { refused = true }
        default:
            break
        }
        guard refused else { return .other(mapped) }
        switch item {
        case .filament:
            if let usage, usage.item == item, usage.count > 0 { return .filamentInUse(usage) }
            return .filamentRefused
        case .vendor:
            return .vendorRefused(usage?.count)
        }
    }
}

extension SpoolmanClient {
    /// `PATCH /filament/{id}`.
    public func updateFilament(_ id: Int, _ patch: CatalogPatch) async throws -> Filament {
        if patch.isEmpty { return try await filament(id) }
        return try await send("PATCH", ["filament", String(id)], json: patch)
    }

    /// `PATCH /vendor/{id}`.
    public func updateVendor(_ id: Int, _ patch: CatalogPatch) async throws -> Vendor {
        if patch.isEmpty { return try await vendor(id) }
        return try await send("PATCH", ["vendor", String(id)], json: patch)
    }

    /// Counts from the server, independent of whichever spool pages the app has loaded.
    public func catalogUsage(_ item: CatalogItem, previewLimit: Int = 20) async throws -> CatalogUsage {
        switch item {
        case .filament(let id):
            var all = SpoolQuery(allowArchived: true, sort: "id:desc")
            all.filamentIDs = [id]
            all.limit = max(1, previewLimit)
            var active = SpoolQuery(allowArchived: false)
            active.filamentIDs = [id]
            active.limit = 1

            let allQuery = all
            let activeQuery = active
            async let allPage = spools(allQuery)
            async let activePage = spools(activeQuery)
            var page = try await allPage
            let activeResult = try await activePage

            var total = page.totalCount
            if total == nil {
                // Without a count, a limited page can't prove the filament is unused.
                var full = allQuery
                full.limit = nil
                page = try await spools(full)
                total = page.totalCount
            }
            let count = max(total ?? 0, page.items.count)
            var archived = 0
            if let pageTotal = total, pageTotal == page.items.count {
                archived = page.items.filter(\.archived).count
            } else if total == nil || count == page.items.count {
                archived = page.items.filter(\.archived).count
            } else if let activeCount = activeResult.totalCount {
                archived = max(0, count - activeCount)
            } else {
                var full = allQuery
                full.limit = nil
                let fullPage = try await spools(full)
                archived = fullPage.items.filter(\.archived).count
            }
            return CatalogUsage(item: item, count: count, archivedCount: archived,
                                spools: Array(page.items.prefix(max(1, previewLimit))))
        case .vendor(let id):
            var query = FilamentQuery(sort: "name:asc,id:desc")
            query.vendorIDs = [id]
            let page = try await filaments(query)
            let matching = page.items.filter { $0.vendor?.id == id }
            return CatalogUsage(item: item, count: matching.count, filaments: matching)
        }
    }

    /// Deletes a filament or vendor after a fresh usage check. Callers confirm first.
    /// Already gone on the server (404) counts as deleted.
    public func deleteCatalogItem(_ item: CatalogItem, confirmedUsage: CatalogUsage? = nil) async throws {
        do {
            let usage = try await catalogUsage(item)
            if usage.blocksDeletion { throw CatalogDeleteError.filamentInUse(usage) }
            if case .vendor = item, let confirmedUsage {
                let before = Set(confirmedUsage.filaments.map(\.id))
                let now = Set(usage.filaments.map(\.id))
                if !now.isSubset(of: before) {
                    throw CatalogDeleteError.usageChanged(usage)
                }
            }
        } catch {
            if let known = error as? CatalogDeleteError { throw known }
            throw CatalogDeleteError.other(SpoolmanError.from(transport: error))
        }

        let segments: [String]
        switch item {
        case .filament(let id): segments = ["filament", String(id)]
        case .vendor(let id): segments = ["vendor", String(id)]
        }
        do {
            _ = try await perform(request("DELETE", segments))
        } catch {
            let mapped = SpoolmanError.from(transport: error)
            if case .notFound = mapped { return }
            var usage: CatalogUsage?
            let provisional = CatalogDeleteError.map(mapped, item: item, usage: nil)
            if case .other = provisional {} else {
                usage = try? await catalogUsage(item)
            }
            throw CatalogDeleteError.map(mapped, item: item, usage: usage)
        }
    }
}

/// Saving a catalog form, including a vendor created along with a new filament.
@MainActor
public enum CatalogSave {
    public static func filament(_ draft: CatalogFilamentDraft, client: SpoolmanClient,
                                vendorCreated: (Vendor) -> Void = { _ in }) async throws -> Filament {
        if let original = draft.original {
            return try await client.updateFilament(original.id, try draft.patch())
        }
        var body = try draft.request()
        if draft.createsVendor {
            let name = FormNumber.text(draft.newVendorName) ?? ""
            let vendor = try await client.createVendor(VendorCreate(name: name))
            vendorCreated(vendor)
            body.vendorID = vendor.id
        }
        return try await client.createFilament(body)
    }

    public static func vendor(_ draft: CatalogVendorDraft, client: SpoolmanClient) async throws -> Vendor {
        if let original = draft.original {
            return try await client.updateVendor(original.id, try draft.patch())
        }
        return try await client.createVendor(try draft.request())
    }
}

extension CatalogFilamentDraft {
    /// After a partial save, so trying again uses the vendor that was created.
    public mutating func useCreatedVendor(_ vendor: Vendor) {
        rememberCreatedVendor(vendor)
    }
}

public enum CatalogMessage {
    public static func error(_ error: Error) -> String {
        if let draft = error as? DraftError { return draft.errorDescription ?? "Check the form." }
        if let deletion = error as? CatalogDeleteError { return deletion.message }
        return SpoolmanError.from(transport: error).userMessage
    }
}
