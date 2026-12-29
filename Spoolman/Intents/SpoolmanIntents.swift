// Spoolman for iOS. Copyright (c) 2026 Shikkie. Personal use and modification allowed;
// no redistribution of modified versions; revenue-generating use needs a license. See LICENSE.

#if canImport(AppIntents)
import AppIntents
import Foundation
import SpoolmanKit

/// "Use 23 grams from spool 12": logs filament use on the selected server.
struct UseFilamentIntent: AppIntent {
    static let title: LocalizedStringResource = "Use Filament"
    static let description = IntentDescription("Logs filament used from a spool on the selected Spoolman server.")
    static let openAppWhenRun = false

    @Parameter(title: "Spool", requestValueDialog: "Which spool?")
    var spool: SpoolEntity

    @Parameter(title: "Amount", requestValueDialog: "How much filament?")
    var amount: Double

    @Parameter(title: "Unit", default: .grams)
    var unit: UseUnitOption

    static var parameterSummary: some ParameterSummary {
        Summary("Use \(\.$amount) \(\.$unit) from \(\.$spool)")
    }

    func perform() async throws -> some IntentResult & ProvidesDialog {
        guard amount.isFinite, amount > 0 else { throw IntentFailure(IntentActionError.invalidAmount) }
        let client: SpoolmanClient
        do {
            client = try await IntentServerAccess.selected().client
        } catch {
            throw IntentFailure(error)
        }
        do {
            let result = try await IntentSpoolActions.use(client: client, spoolID: spool.id, amount: amount,
                                                          unit: unit.unit)
            return .result(dialog: IntentDialog(stringLiteral: result.dialog))
        } catch {
            throw IntentFailure(error)
        }
    }
}

/// Reweighs a spool from its gross weight on the scale.
struct ReweighSpoolIntent: AppIntent {
    static let title: LocalizedStringResource = "Reweigh Spool"
    static let description = IntentDescription(
        "Updates a spool from its weight on the scale (spool plus filament) on the selected Spoolman server.")
    static let openAppWhenRun = false

    @Parameter(title: "Spool", requestValueDialog: "Which spool?")
    var spool: SpoolEntity

    @Parameter(title: "Gross weight (g)", requestValueDialog: "What does the scale read, in grams?")
    var grossWeight: Double

    static var parameterSummary: some ParameterSummary {
        Summary("Reweigh \(\.$spool) at \(\.$grossWeight) g")
    }

    func perform() async throws -> some IntentResult & ProvidesDialog {
        guard grossWeight.isFinite, grossWeight >= 0 else {
            throw IntentFailure(IntentActionError.invalidGrossWeight)
        }
        let server: SavedServer
        let client: SpoolmanClient
        do {
            (server, client) = try await IntentServerAccess.selected()
        } catch {
            throw IntentFailure(error)
        }
        let features = await IntentServerAccess.features(server: server, client: client)
        do {
            let result = try await IntentSpoolActions.reweigh(client: client, spoolID: spool.id,
                                                             grossWeight: grossWeight, features: features)
            return .result(dialog: IntentDialog(stringLiteral: result.dialog))
        } catch {
            throw IntentFailure(error)
        }
    }
}

/// Phrases Siri understands, and the shortcuts the Shortcuts app lists for Spoolman.
struct SpoolmanShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(
            intent: UseFilamentIntent(),
            phrases: [
                "Use filament in \(.applicationName)",
                "Log filament use in \(.applicationName)",
                "Use filament from \(\.$spool) in \(.applicationName)",
                "Log filament use from \(\.$spool) in \(.applicationName)",
            ],
            shortTitle: "Use Filament",
            systemImageName: "scalemass"
        )
        AppShortcut(
            intent: ReweighSpoolIntent(),
            phrases: [
                "Reweigh a spool in \(.applicationName)",
                "Reweigh \(\.$spool) in \(.applicationName)",
            ],
            shortTitle: "Reweigh Spool",
            systemImageName: "shippingbox"
        )
    }
}
#endif
