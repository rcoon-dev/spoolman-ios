// Spoolman for iOS. Copyright (c) 2026 Shikkie. Personal use and modification allowed;
// no redistribution of modified versions; revenue-generating use needs a license. See LICENSE.

import Foundation

/// The request that reverses a use or a reweigh.
public enum SpoolUndoRequest: Equatable, Sendable {
    case use(SpoolUse)
    case patch(SpoolPatch)
}

/// One successful use or reweigh, with the server's spool before and after it.
public struct SpoolUndoRecord: Equatable, Sendable, Identifiable {
    public enum Kind: Equatable, Sendable {
        case use
        case reweigh
    }

    public let id: UUID
    public let kind: Kind
    public let before: Spool
    public let after: Spool
    public var message: String
    public internal(set) var expiresAt: Date

    public init(kind: Kind, before: Spool, after: Spool, message: String = "",
                expiresAt: Date = .distantFuture) {
        self.id = UUID()
        self.kind = kind
        self.before = before
        self.after = after
        self.message = message
        self.expiresAt = expiresAt
    }

    public var spoolID: Int { before.id }

    public var changedWeights: Bool {
        before.usedWeight != after.usedWeight || before.initialWeight != after.initialWeight
    }

    /// Use (by weight or length, putting back included) is reversed by the opposite of the
    /// change the server actually made, so a put-back that stopped at zero is reversed exactly.
    /// A reweigh is reversed by restoring its weights with one PATCH.
    public var request: SpoolUndoRequest {
        switch kind {
        case .use:
            let difference: Double = before.usedWeight - after.usedWeight
            return .use(.weight(difference))
        case .reweigh:
            var patch = SpoolPatch()
            patch.usedWeight = .set(before.usedWeight)
            if before.initialWeight != after.initialWeight {
                if let initial = before.initialWeight {
                    patch.initialWeight = .set(initial)
                } else {
                    patch.initialWeight = .clear
                }
            }
            return .patch(patch)
        }
    }

    /// False when the spool's weights or filament changed since this action.
    public func canReverse(current: Spool) -> Bool {
        current.id == after.id
            && current.usedWeight == after.usedWeight
            && current.initialWeight == after.initialWeight
            && current.filament.id == after.filament.id
    }
}

/// Holds the most recent undoable action for one server. Not persisted.
@MainActor
public final class SpoolUndoController {
    public enum Update: Sendable {
        case spool(Spool)
        case deleted(Int)
    }

    public static let defaultWindow: TimeInterval = 10

    public private(set) var pending: SpoolUndoRecord? { didSet { onChange?() } }
    public private(set) var failure: String? { didSet { onChange?() } }
    public private(set) var isUndoing = false { didSet { onChange?() } }
    public private(set) var isRecording = false { didSet { onChange?() } }

    private let client: SpoolmanClient
    private let now: @MainActor () -> Date
    private let automaticExpiration: Bool
    private var expiryTask: Task<Void, Never>?
    private var window: TimeInterval = SpoolUndoController.defaultWindow
    public var onUpdate: (@MainActor (Update) -> Void)?
    /// Called whenever what the undo toast shows changes.
    public var onChange: (@MainActor () -> Void)?

    public init(client: SpoolmanClient,
                now: @escaping @MainActor () -> Date = { Date() },
                automaticExpiration: Bool = true) {
        self.client = client
        self.now = now
        self.automaticExpiration = automaticExpiration
    }

    public var isBusy: Bool { isUndoing || isRecording }

    /// Logs a use and remembers it. The spool is read first so the record starts from the
    /// server's state, not from a possibly stale copy on screen.
    public func use(_ spool: Spool, _ request: SpoolUse, message: String,
                    window: TimeInterval = SpoolUndoController.defaultWindow) async throws -> Spool {
        try await record(.use, spoolID: spool.id, message: message, window: window) { _, client in
            try await client.use(spool.id, request)
        }
    }

    /// Reweighs and remembers it, including the PATCH fallback for servers before 0.17.
    public func reweigh(_ spool: Spool, grossWeight: Double, features: ServerFeatures, message: String,
                        window: TimeInterval = SpoolUndoController.defaultWindow) async throws -> Spool {
        try await record(.reweigh, spoolID: spool.id, message: message, window: window, prepare: { before in
            // The user confirms a reset of the initial weight. If the server's spool changed so
            // that this reading now resets it, stop and let the user review it.
            if Self.resets(before, grossWeight) && !Self.resets(spool, grossWeight) {
                throw DraftError.invalid("This spool changed on the server, and this reading would now reset its initial weight. Review it and save again.")
            }
        }) { before, client in
            try await client.reweigh(before, grossWeight: grossWeight, features: features)
        }
    }

    private static func resets(_ spool: Spool, _ grossWeight: Double) -> Bool {
        guard case .success(let plan) = ReweighPlan.make(spool: spool, grossWeight: grossWeight) else {
            return false
        }
        if case .resetInitial = plan.outcome { return true }
        return false
    }

    private func record(_ kind: SpoolUndoRecord.Kind, spoolID: Int, message: String, window: TimeInterval,
                        prepare: ((Spool) throws -> Void)? = nil,
                        action: (Spool, SpoolmanClient) async throws -> Spool) async throws -> Spool {
        guard !isBusy else {
            throw DraftError.invalid("Another change to a spool is still being saved. Try again in a moment.")
        }
        isRecording = true
        defer { isRecording = false }

        let before: Spool
        do {
            before = try await client.spool(spoolID)
        } catch {
            if case .notFound = SpoolmanError.from(transport: error) {
                onUpdate?(.deleted(spoolID))
            }
            throw error
        }

        do {
            try prepare?(before)
        } catch {
            onUpdate?(.spool(before))
            throw error
        }

        // Only the most recent action can be undone.
        clearPending()
        failure = nil

        let after: Spool
        do {
            after = try await action(before, client)
        } catch {
            onUpdate?(.spool(before))
            _ = await refresh(spoolID)
            throw error
        }
        onUpdate?(.spool(after))

        self.window = window
        let item = SpoolUndoRecord(kind: kind, before: before, after: after, message: message,
                                   expiresAt: now().addingTimeInterval(window))
        if item.changedWeights {
            pending = item
            schedule(item.id)
        }
        return after
    }

    /// Reverses the action with this id, if it is still the most recent one and has not expired.
    /// Returns true when the reversal was saved.
    @discardableResult
    public func undo(_ id: UUID) async -> Bool {
        guard !isBusy, let item = pending, item.id == id else { return false }
        guard now() < item.expiresAt else {
            expire(id)
            return false
        }
        isUndoing = true
        expiryTask?.cancel()
        failure = nil
        defer {
            isUndoing = false
            if let remaining = pending, remaining.id == id {
                renew()
            }
        }

        let current: Spool
        do {
            current = try await client.spool(item.spoolID)
        } catch {
            if case .notFound = SpoolmanError.from(transport: error) {
                onUpdate?(.deleted(item.spoolID))
                clearPending()
            }
            failure = "Couldn't undo: " + SpoolmanError.from(transport: error).userMessage
            return false
        }
        onUpdate?(.spool(current))

        guard item.canReverse(current: current) else {
            clearPending()
            failure = "Couldn't undo: spool #\(item.spoolID) has changed since then. The app now shows its current weights."
            return false
        }

        let reversed: Spool
        do {
            switch item.request {
            case .use(let request):
                reversed = try await client.use(item.spoolID, request)
            case .patch(let patch):
                reversed = try await client.updateSpool(item.spoolID, patch)
            }
        } catch {
            let mapped = SpoolmanError.from(transport: error)
            let refreshed = await refresh(item.spoolID)
            var text = "Couldn't undo: " + mapped.userMessage
            if !Self.definitelyRejected(mapped) {
                // The server may have applied it. Never send a relative change twice.
                clearPending()
                if refreshed {
                    text += " Check the spool's current weights."
                } else {
                    text += " Pull to refresh the spool to check its current weights."
                }
            } else if case .notFound = mapped {
                clearPending()
            }
            failure = text
            return false
        }

        clearPending()
        onUpdate?(.spool(reversed))
        if !(await refresh(item.spoolID)) {
            failure = "Undid the change to spool #\(item.spoolID), but couldn't refresh it. Pull to refresh to load the latest data."
        }
        return true
    }

    /// Dismisses the undo offer or the error. Ignored while an undo is being saved.
    public func dismiss() {
        guard !isUndoing else { return }
        clearPending()
        failure = nil
    }

    /// Ends the undo window for this action.
    public func expire(_ id: UUID) {
        guard !isUndoing, pending?.id == id else { return }
        clearPending()
    }

    private func clearPending() {
        expiryTask?.cancel()
        expiryTask = nil
        pending = nil
    }

    private func renew() {
        guard var item = pending else { return }
        item.expiresAt = now().addingTimeInterval(window)
        pending = item
        schedule(item.id)
    }

    private func schedule(_ id: UUID) {
        expiryTask?.cancel()
        expiryTask = nil
        guard automaticExpiration else { return }
        let seconds = max(0, window)
        expiryTask = Task { @MainActor [weak self] in
            do {
                try await Task.sleep(nanoseconds: UInt64(seconds * 1_000_000_000))
            } catch {
                return
            }
            guard !Task.isCancelled else { return }
            self?.expire(id)
        }
    }

    private func refresh(_ id: Int) async -> Bool {
        do {
            let fresh = try await client.spool(id)
            onUpdate?(.spool(fresh))
            return true
        } catch {
            if case .notFound = SpoolmanError.from(transport: error) {
                onUpdate?(.deleted(id))
                return true
            }
            return false
        }
    }

    private static func definitelyRejected(_ error: SpoolmanError) -> Bool {
        switch error {
        case .needsCredentials, .refused, .validation, .notFound, .insecureHTTP, .invalidAddress:
            return true
        case .server, .unreachable, .untrustedCertificate, .decoding, .notSpoolman, .cancelled:
            return false
        }
    }
}
