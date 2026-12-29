// Spoolman for iOS. Copyright (c) 2026 Shikkie. Personal use and modification allowed;
// no redistribution of modified versions; revenue-generating use needs a license. See LICENSE.

#if canImport(AppIntents)
import AppIntents
import Foundation
import SpoolmanKit

/// Loads the selected server for intents and entity queries, without any UI.
enum IntentServerAccess {
    /// The selected server and its client (proxy secret read from the Keychain per request).
    @MainActor
    static func selected() throws -> (server: SavedServer, client: SpoolmanClient) {
        try ServerRegistry.appRegistry().selectedClient()
    }

    /// Every spool on the selected server, archived included.
    static func allSpools() async throws -> [Spool] {
        let client = try await selected().client
        do {
            return try await client.spools(SpoolQuery(allowArchived: true)).items
        } catch {
            throw IntentFailure(IntentActionError.server(SpoolmanError.from(transport: error)))
        }
    }

    /// Features of the selected server, from its last known version or from `/info`.
    static func features(server: SavedServer, client: SpoolmanClient) async -> ServerFeatures {
        if let version = server.serverVersion, !version.isEmpty {
            return ServerFeatures(version: version)
        }
        let version = (try? await client.info().version) ?? ""
        return ServerFeatures(version: version)
    }
}

/// An error Siri and Shortcuts show with its own message.
struct IntentFailure: Error, CustomLocalizedStringResourceConvertible {
    let message: String

    init(_ error: Error) {
        if let action = error as? IntentActionError {
            message = action.message
        } else if let failure = error as? IntentFailure {
            message = failure.message
        } else {
            message = SpoolmanError.from(transport: error).userMessage
        }
    }

    var localizedStringResource: LocalizedStringResource { "\(message)" }
}

/// A spool, as a parameter of the Use Filament and Reweigh shortcuts.
struct SpoolEntity: AppEntity {
    static let typeDisplayRepresentation = TypeDisplayRepresentation(name: "Spool")
    static let defaultQuery = SpoolEntityQuery()

    /// The Spoolman spool id.
    var id: Int
    var title: String
    var subtitle: String

    init(_ spool: IntentSpool) {
        id = spool.id
        title = spool.title
        subtitle = spool.subtitle
    }

    var displayRepresentation: DisplayRepresentation {
        DisplayRepresentation(title: "\(title)", subtitle: "\(subtitle)")
    }
}

/// Looks spools up by id (saved shortcuts) and by name or number (Siri and the picker search).
struct SpoolEntityQuery: EntityStringQuery {
    func entities(for identifiers: [Int]) async throws -> [SpoolEntity] {
        let spools = try await IntentServerAccess.allSpools()
        return IntentSpoolSearch.ordered(spools, byIDs: identifiers).map { SpoolEntity(IntentSpool($0)) }
    }

    func entities(matching string: String) async throws -> [SpoolEntity] {
        let spools = try await IntentServerAccess.allSpools()
        return IntentSpoolSearch.matches(string, in: spools).map { SpoolEntity(IntentSpool($0)) }
    }

    func suggestedEntities() async throws -> [SpoolEntity] {
        let spools = try await IntentServerAccess.allSpools()
        return IntentSpoolSearch.suggestions(spools).map { SpoolEntity(IntentSpool($0)) }
    }
}

/// Grams, metres or millimetres, the same units as the app's Use screen.
enum UseUnitOption: String, AppEnum {
    case grams
    case metres
    case millimetres

    static let typeDisplayRepresentation = TypeDisplayRepresentation(name: "Unit")
    static let caseDisplayRepresentations: [UseUnitOption: DisplayRepresentation] = [
        .grams: "Grams",
        .metres: "Metres",
        .millimetres: "Millimetres",
    ]

    var unit: UseUnit {
        switch self {
        case .grams: return .grams
        case .metres: return .metres
        case .millimetres: return .millimetres
        }
    }
}
#endif
