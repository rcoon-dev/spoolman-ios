// Spoolman for iOS. Copyright (c) 2026 Shikkie. Personal use and modification allowed;
// no redistribution of modified versions; revenue-generating use needs a license. See LICENSE.

import Foundation
import Observation
import SpoolmanKit
#if canImport(UIKit)
import UIKit
#endif

/// The observable mirror of the Kit's undo controller, for SwiftUI.
@Observable
@MainActor
final class SpoolUndoState {
    let controller: SpoolUndoController
    private(set) var pending: SpoolUndoRecord?
    private(set) var failure: String?
    private(set) var isUndoing = false
    private(set) var isBusy = false

    init(connection: ServerConnection) {
        let controller = SpoolUndoController(client: connection.client)
        self.controller = controller
        controller.onUpdate = { [weak connection] update in
            guard let connection else { return }
            switch update {
            case .spool(let spool): connection.upsert(spool)
            case .deleted(let id): connection.removeSpool(id)
            }
        }
        controller.onChange = { [weak self] in
            self?.synchronize()
        }
    }

    private func synchronize() {
        pending = controller.pending
        failure = controller.failure
        isUndoing = controller.isUndoing
        isBusy = controller.isBusy
    }
}

/// Keeps one undo state per live connection. Entries go away with their connection, so
/// switching or forgetting a server discards that server's undo.
@MainActor
private enum SpoolUndoStore {
    final class Entry {
        weak var connection: ServerConnection?
        let state: SpoolUndoState

        init(connection: ServerConnection, state: SpoolUndoState) {
            self.connection = connection
            self.state = state
        }
    }

    static var entries: [ObjectIdentifier: Entry] = [:]
}

extension ServerConnection {
    var undoState: SpoolUndoState {
        let key = ObjectIdentifier(self)
        if let entry = SpoolUndoStore.entries[key], entry.connection === self {
            return entry.state
        }
        SpoolUndoStore.entries = SpoolUndoStore.entries.filter { $0.value.connection != nil }
        let state = SpoolUndoState(connection: self)
        SpoolUndoStore.entries[key] = SpoolUndoStore.Entry(connection: self, state: state)
        return state
    }

    var spoolUndo: SpoolUndoController { undoState.controller }

    /// VoiceOver and Switch Control users get more time to reach the Undo button.
    var undoWindow: TimeInterval {
        #if canImport(UIKit)
        if UIAccessibility.isVoiceOverRunning || UIAccessibility.isSwitchControlRunning {
            return 30
        }
        #endif
        return SpoolUndoController.defaultWindow
    }

    func undoLastAction(_ id: UUID) async {
        guard let item = spoolUndo.pending, item.id == id else { return }
        let undone = await spoolUndo.undo(id)
        if undone {
            announce("Undid the last change to spool #\(item.spoolID).")
        }
    }
}
