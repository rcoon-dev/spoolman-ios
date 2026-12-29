// Spoolman for iOS. Copyright (c) 2026 Shikkie. Personal use and modification allowed;
// no redistribution of modified versions; revenue-generating use needs a license. See LICENSE.

import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// A spool as Siri, Shortcuts and Spotlight show it: the spool id, a title and a subtitle.
/// Plain data so the matching and formatting are tested on Linux; the app wraps it in an
/// `AppEntity`.
public struct IntentSpool: Hashable, Sendable, Identifiable {
    public var id: Int
    /// "Vendor - Name", or the part that is set.
    public var name: String
    public var material: String?
    public var location: String?
    public var remainingWeight: Double?
    public var archived: Bool

    public init(id: Int, name: String, material: String? = nil, location: String? = nil,
                remainingWeight: Double? = nil, archived: Bool = false) {
        self.id = id
        self.name = name
        self.material = material
        self.location = location
        self.remainingWeight = remainingWeight
        self.archived = archived
    }

    public init(_ spool: Spool) {
        self.init(id: spool.id, name: spool.filament.displayName, material: spool.filament.material,
                  location: spool.location, remainingWeight: spool.remainingWeight, archived: spool.archived)
    }

    /// "#12 Vendor - Name".
    public var title: String { "#\(id) \(name)" }

    /// "PLA · 677 g left · Shelf A", with "(archived)" at the end for archived spools.
    public var subtitle: String {
        var parts: [String] = []
        if let material, !material.isEmpty { parts.append(material) }
        if let remainingWeight { parts.append("\(SpoolmanFormat.weight(remainingWeight)) left") }
        if let location, !location.isEmpty { parts.append(location) }
        if archived { parts.append("(archived)") }
        return parts.joined(separator: " · ")
    }

    /// "spool 12, Vendor - Name", for spoken results.
    public var spokenName: String { "spool \(id), \(name)" }
}

/// Finds spools for Shortcuts' spool picker and for Siri's name lookup.
public enum IntentSpoolSearch {
    /// The spool id in text such as "12", "#12", "spool 12", "Spool #12" or "number 12".
    /// Nil when the text is not just an id.
    public static func spoolID(in text: String) -> Int? {
        var cleaned = text.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        for prefix in ["spool", "number", "no.", "no", "id"] where cleaned.hasPrefix(prefix) {
            let rest = cleaned.dropFirst(prefix.count)
            // Only strip a whole word, so "nougat" or "idea" stay names.
            if let first = rest.first, first.isWhitespace || first == "#" {
                cleaned = rest.trimmingCharacters(in: .whitespaces)
                break
            }
        }
        if cleaned.hasPrefix("#") { cleaned = String(cleaned.dropFirst()).trimmingCharacters(in: .whitespaces) }
        guard !cleaned.isEmpty, cleaned.allSatisfy(\.isNumber), let id = Int(cleaned), id > 0 else { return nil }
        return id
    }

    /// Spools matching what the user said or typed. An id matches that spool exactly (archived
    /// included, so the intent can explain that it is archived). Otherwise every word must appear
    /// in the spool's id, filament, vendor, material, location, lot, article number or comment,
    /// like the spool list's search. Active spools come first, then newest first.
    public static func matches(_ text: String, in spools: [Spool]) -> [Spool] {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return suggestions(spools) }
        if let id = spoolID(in: trimmed) {
            return spools.filter { $0.id == id }
        }
        let filter = SpoolFilter(search: trimmed, showArchived: true)
        return ordered(spools.filter(filter.matches))
    }

    /// Spools offered when the picker opens: active spools, most recently used first.
    public static func suggestions(_ spools: [Spool], limit: Int = 50) -> [Spool] {
        let active = spools.filter { !$0.archived }
        let sorted = active.sorted { a, b in
            switch (a.lastUsed, b.lastUsed) {
            case let (x?, y?) where x != y: return x > y
            case (_?, nil): return true
            case (nil, _?): return false
            default: return a.id > b.id
            }
        }
        return Array(sorted.prefix(max(0, limit)))
    }

    /// Keeps the caller's order of ids and drops ids that no longer exist.
    public static func ordered(_ spools: [Spool], byIDs ids: [Int]) -> [Spool] {
        ids.compactMap { id in spools.first { $0.id == id } }
    }

    static func ordered(_ spools: [Spool]) -> [Spool] {
        spools.sorted { a, b in
            if a.archived != b.archived { return !a.archived }
            return a.id > b.id
        }
    }
}

/// Why an intent could not finish. `message` is safe to speak or show: it never contains a
/// proxy secret.
public enum IntentActionError: Error, Equatable, Sendable {
    case noServer
    case serversUnreadable
    case spoolNotFound(Int)
    case archived(Int)
    case invalidAmount
    case invalidGrossWeight
    /// A reweigh above a full spool resets the initial weight, which needs a confirmation in the app.
    case wouldResetInitialWeight(Int)
    case server(SpoolmanError)

    public var message: String {
        switch self {
        case .noServer:
            return "No Spoolman server is set up. Open Spoolman and add a server first."
        case .serversUnreadable:
            return "Spoolman couldn't read its saved servers. Open the app to check them."
        case .spoolNotFound(let id):
            return "Spool \(id) was not found on the selected server."
        case .archived(let id):
            return "Spool \(id) is archived. Unarchive it in Spoolman to log use or reweigh it."
        case .invalidAmount:
            return "Enter an amount above 0."
        case .invalidGrossWeight:
            return "Enter what the scale reads, in grams."
        case .wouldResetInitialWeight(let id):
            return "That reading is heavier than a full spool \(id), which would reset its initial weight. Reweigh it in the Spoolman app to confirm."
        case .server(let error):
            return error.userMessage
        }
    }
}

/// What an intent did, with the dialog Siri speaks and Shortcuts shows.
public struct IntentActionResult: Equatable, Sendable {
    public var before: Spool
    public var after: Spool
    public var dialog: String
}

/// "Use filament" and "Reweigh spool" for App Intents, against one client.
public enum IntentSpoolActions {
    /// Logs use by weight (grams) or length (metres or millimetres). Lengths are sent as
    /// `use_length` in mm, and Spoolman converts them with the filament's density and diameter.
    public static func use(client: SpoolmanClient, spoolID: Int, amount: Double,
                           unit: UseUnit) async throws -> IntentActionResult {
        guard amount.isFinite, amount > 0 else { throw IntentActionError.invalidAmount }
        let before = try await loadSpool(client, spoolID)
        let draft = UseDraft(amount: String(amount), unit: unit)
        guard let request = draft.request else { throw IntentActionError.invalidAmount }
        let after: Spool
        do {
            after = try await client.use(spoolID, request)
        } catch {
            throw mapWrite(error, spoolID: spoolID)
        }
        return IntentActionResult(before: before, after: after,
                                  dialog: useDialog(amount: amount, unit: unit, before: before, after: after))
    }

    /// Reweighs from a gross scale reading (spool plus filament). Refuses a reading that would
    /// reset the initial weight, because the app asks for confirmation before doing that.
    public static func reweigh(client: SpoolmanClient, spoolID: Int, grossWeight: Double,
                               features: ServerFeatures) async throws -> IntentActionResult {
        guard grossWeight.isFinite, grossWeight >= 0 else { throw IntentActionError.invalidGrossWeight }
        let before = try await loadSpool(client, spoolID)
        if case .success(let plan) = ReweighPlan.make(spool: before, grossWeight: grossWeight),
           case .resetInitial = plan.outcome {
            throw IntentActionError.wouldResetInitialWeight(spoolID)
        }
        let after: Spool
        do {
            after = try await client.reweigh(before, grossWeight: grossWeight, features: features)
        } catch let error as DraftError {
            throw IntentActionError.server(.validation(error.errorDescription ?? ""))
        } catch {
            throw mapWrite(error, spoolID: spoolID)
        }
        return IntentActionResult(before: before, after: after,
                                  dialog: reweighDialog(grossWeight: grossWeight, after: after))
    }

    /// The spool, or a clear "not found" / "archived" error.
    public static func loadSpool(_ client: SpoolmanClient, _ id: Int) async throws -> Spool {
        let spool: Spool
        do {
            spool = try await client.spool(id)
        } catch {
            let mapped = SpoolmanError.from(transport: error)
            if case .notFound = mapped { throw IntentActionError.spoolNotFound(id) }
            throw IntentActionError.server(mapped)
        }
        if spool.archived { throw IntentActionError.archived(id) }
        return spool
    }

    static func mapWrite(_ error: Error, spoolID: Int) -> IntentActionError {
        let mapped = SpoolmanError.from(transport: error)
        if case .notFound = mapped { return .spoolNotFound(spoolID) }
        return .server(mapped)
    }

    /// "Used 23 g from spool 12, PLA Galaxy Black. 677 g left."
    /// Lengths add the grams Spoolman took off: "Used 2 m (5.9 g) from spool 12, …".
    public static func useDialog(amount: Double, unit: UseUnit, before: Spool, after: Spool) -> String {
        let used = SpoolmanFormat.roundGrams(after.usedWeight - before.usedWeight)
        var what: String
        switch unit {
        case .grams:
            what = SpoolmanFormat.gramsWithUnit(amount)
        case .metres:
            what = "\(SpoolmanFormat.grams(amount)) m (\(SpoolmanFormat.gramsWithUnit(used)))"
        case .millimetres:
            what = "\(SpoolmanFormat.millimetres(amount)) (\(SpoolmanFormat.gramsWithUnit(used)))"
        }
        var text = "Used \(what) from \(IntentSpool(after).spokenName)."
        if used < -0.005 {
            text = "Logged \(what) on \(IntentSpool(after).spokenName), but its used weight went down."
        }
        return text + leftSuffix(after)
    }

    /// "Reweighed spool 12, PLA Galaxy Black: 820 g on the scale. 677 g left."
    public static func reweighDialog(grossWeight: Double, after: Spool) -> String {
        "Reweighed \(IntentSpool(after).spokenName): \(SpoolmanFormat.gramsWithUnit(grossWeight)) on the scale."
            + leftSuffix(after)
    }

    static func leftSuffix(_ spool: Spool) -> String {
        guard let remaining = spool.remainingWeight else { return "" }
        if remaining < 0 { return " \(SpoolmanFormat.gramsWithUnit(-remaining)) more than Spoolman thought was left." }
        return " \(SpoolmanFormat.weight(remaining)) left."
    }
}

extension ServerRegistry {
    /// The registry the app uses, for code that runs without the UI, such as App Intents.
    /// Same file and same Keychain service as `AppModel`, so the selected server and its proxy
    /// secret are the ones the user picked in the app.
    @MainActor
    public static func appRegistry() -> ServerRegistry {
        #if canImport(Security)
        let secrets: any SecretStore = KeychainSecretStore(service: "dev.rcoon.spoolman")
        #else
        let secrets: any SecretStore = InMemorySecretStore()
        #endif
        return ServerRegistry(fileURL: defaultFileURL(), secrets: secrets)
    }

    /// The selected server and a client that reads its proxy secret from the Keychain on each
    /// request, or why there is none.
    @MainActor
    public func selectedClient() throws -> (server: SavedServer, client: SpoolmanClient) {
        if loadError != nil { throw IntentActionError.serversUnreadable }
        guard let server = selected else { throw IntentActionError.noServer }
        return (server, client(for: server))
    }
}
