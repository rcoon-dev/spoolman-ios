// Spoolman for iOS. Copyright (c) 2026 Shikkie. Personal use and modification allowed;
// no redistribution of modified versions; revenue-generating use needs a license. See LICENSE.

import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
import Testing
@testable import SpoolmanKit

/// A small stateful spool server for undo tests.
private final class UndoFakeServer: @unchecked Sendable {
    private let lock = NSLock()
    private var spool: Spool
    private var failures: [String: StubServer.Reply] = [:]
    private var applyThenFail: Set<String> = []

    init(used: Double = 100, initial: Double? = 1000) throws {
        var value = try Fixture.decode(Spool.self, "spool")
        value.usedWeight = used
        value.initialWeight = initial
        spool = value
    }

    var current: Spool {
        lock.lock()
        defer { lock.unlock() }
        return spool
    }

    func change(used: Double) {
        lock.lock()
        defer { lock.unlock() }
        spool.usedWeight = used
    }

    func fail(_ method: String, _ reply: StubServer.Reply, apply: Bool = false) {
        lock.lock()
        defer { lock.unlock() }
        failures[method] = reply
        if apply { applyThenFail.insert(method) }
    }

    func handle(_ seen: StubServer.Seen) -> StubServer.Reply {
        lock.lock()
        defer { lock.unlock() }
        let failure = failures.removeValue(forKey: seen.method)
        let applies = applyThenFail.remove(seen.method) != nil
        if let failure, !applies { return failure }

        let body = (try? JSONSerialization.jsonObject(with: seen.body)) as? [String: Any] ?? [:]
        if seen.method == "PUT", seen.target.hasSuffix("/use") {
            var delta = body["use_weight"] as? Double ?? 0
            if let length = body["use_length"] as? Double {
                delta = length / 100
            }
            spool.usedWeight = max(0, spool.usedWeight + delta)
        } else if seen.method == "PUT", seen.target.hasSuffix("/measure") {
            let gross = body["weight"] as? Double ?? 0
            let tare = spool.spoolWeight ?? 0
            let initial = spool.initialWeight ?? 0
            if gross > initial + tare {
                spool.initialWeight = gross - tare
                spool.usedWeight = 0
            } else {
                spool.usedWeight = max(0, initial + tare - gross)
            }
        } else if seen.method == "PATCH" {
            if let used = body["used_weight"] as? Double { spool.usedWeight = used }
            if body["initial_weight"] is NSNull {
                spool.initialWeight = nil
            } else if let initial = body["initial_weight"] as? Double {
                spool.initialWeight = initial
            }
        }
        if let failure { return failure }
        guard let data = try? JSONEncoder().encode(spool) else {
            return .json(500, "{}")
        }
        return .data(200, data)
    }
}

@MainActor
private final class UndoTestClock {
    var date = Date(timeIntervalSince1970: 1000)
}

@MainActor
private struct UndoHarness {
    let fake: UndoFakeServer
    let stub: StubServer
    let controller: SpoolUndoController
    let clock: UndoTestClock

    init(used: Double = 100, initial: Double? = 1000) throws {
        let fake = try UndoFakeServer(used: used, initial: initial)
        let stub = StubServer { seen in fake.handle(seen) }
        let clock = UndoTestClock()
        self.fake = fake
        self.stub = stub
        self.clock = clock
        controller = SpoolUndoController(client: stub.client(), now: { clock.date }, automaticExpiration: false)
    }

    func use(_ request: SpoolUse = .weight(25)) async throws -> SpoolUndoRecord {
        _ = try await controller.use(fake.current, request, message: "Used filament.")
        return try #require(controller.pending)
    }

    func reweigh(_ gross: Double, version: String = "0.27.1") async throws -> SpoolUndoRecord {
        _ = try await controller.reweigh(fake.current, grossWeight: gross,
                                         features: ServerFeatures(version: version), message: "Reweighed.")
        return try #require(controller.pending)
    }

    var methods: [String] { stub.requests.map { $0.method } }

    func lastWrite() throws -> StubServer.Seen {
        let writes = stub.requests.filter { $0.method != "GET" }
        return try #require(writes.last)
    }

    func body(_ seen: StubServer.Seen) -> [String: Any] {
        (try? JSONSerialization.jsonObject(with: seen.body)) as? [String: Any] ?? [:]
    }
}

@MainActor
private final class UndoUpdates {
    var spools: [Spool] = []
    var deleted: [Int] = []

    func receive(_ update: SpoolUndoController.Update) {
        switch update {
        case .spool(let spool): spools.append(spool)
        case .deleted(let id): deleted.append(id)
        }
    }
}

@Suite @MainActor
struct SpoolUndoTests {
    @Test func weightUseIsReversedByNegativeWeight() async throws {
        let h = try UndoHarness()
        let item = try await h.use()
        #expect(item.request == .use(.weight(-25)))
        let undone = await h.controller.undo(item.id)
        #expect(undone)
        let write = try h.lastWrite()
        #expect(write.method == "PUT")
        #expect(write.target == "/api/v1/spool/1/use")
        #expect(h.body(write)["use_weight"] as? Double == -25)
        #expect(h.fake.current.usedWeight == 100)
        #expect(h.controller.pending == nil)
        #expect(h.methods == ["GET", "PUT", "GET", "PUT", "GET"])
    }

    @Test func lengthUseAndPutBackAreReversedInGrams() async throws {
        let h = try UndoHarness()
        let length = try await h.use(.length(2000))
        #expect(length.request == .use(.weight(-20)))
        #expect(await h.controller.undo(length.id))
        #expect(h.fake.current.usedWeight == 100)

        let back = try await h.use(.weight(-30))
        #expect(back.request == .use(.weight(30)))
        #expect(await h.controller.undo(back.id))
        #expect(h.fake.current.usedWeight == 100)

        // The server stops at zero, so only the 100 g it removed are put back.
        let clamped = try await h.use(.weight(-500))
        #expect(clamped.request == .use(.weight(100)))
        #expect(await h.controller.undo(clamped.id))
        #expect(h.fake.current.usedWeight == 100)
    }

    @Test func reweighRestoresUsedWeightOnly() async throws {
        let h = try UndoHarness()
        let item = try await h.reweigh(840)
        #expect(h.fake.current.usedWeight == 300)
        #expect(await h.controller.undo(item.id))
        let write = try h.lastWrite()
        #expect(write.method == "PATCH")
        #expect(write.target == "/api/v1/spool/1")
        let body = h.body(write)
        #expect(Array(body.keys) == ["used_weight"])
        #expect(body["used_weight"] as? Double == 100)
        #expect(h.fake.current.usedWeight == 100)
    }

    @Test func resetReweighRestoresBothWeightsInOnePatch() async throws {
        let h = try UndoHarness()
        let item = try await h.reweigh(1340)
        #expect(h.fake.current.initialWeight == 1200)
        #expect(await h.controller.undo(item.id))
        let body = h.body(try h.lastWrite())
        #expect(Set(body.keys) == Set(["used_weight", "initial_weight"]))
        #expect(body["used_weight"] as? Double == 100)
        #expect(body["initial_weight"] as? Double == 1000)
        #expect(h.fake.current.initialWeight == 1000)
        #expect(h.fake.current.usedWeight == 100)
    }

    @Test func resetRestoresAnUnsetInitialWeightAsNull() async throws {
        let h = try UndoHarness(used: 0, initial: nil)
        let before = h.fake.current
        var after = before
        after.initialWeight = 1200
        let item = SpoolUndoRecord(kind: .reweigh, before: before, after: after)
        var patch = SpoolPatch()
        patch.usedWeight = .set(0)
        patch.initialWeight = .clear
        #expect(item.request == .patch(patch))
        let data = try JSONEncoder().encode(patch)
        let object = try JSONSerialization.jsonObject(with: data) as? [String: Any]
        #expect(object?["initial_weight"] is NSNull)
    }

    @Test func legacyReweighCanBeUndone() async throws {
        let h = try UndoHarness()
        let item = try await h.reweigh(840, version: "0.16.0")
        #expect(h.fake.current.usedWeight == 300)
        #expect(await h.controller.undo(item.id))
        #expect(h.fake.current.usedWeight == 100)
    }

    @Test func startsFromTheServersCurrentSpool() async throws {
        let h = try UndoHarness()
        let stale = h.fake.current
        h.fake.change(used: 200)
        _ = try await h.controller.reweigh(stale, grossWeight: 1340,
                                           features: ServerFeatures(version: "0.27.1"), message: "Reweighed.")
        let item = try #require(h.controller.pending)
        #expect(item.before.usedWeight == 200)
        #expect(await h.controller.undo(item.id))
        #expect(h.fake.current.usedWeight == 200)
    }

    @Test func onlyTheMostRecentActionCanBeUndoneOnce() async throws {
        let h = try UndoHarness()
        let first = try await h.use(.weight(10))
        let second = try await h.reweigh(840)
        let count = h.stub.requests.count
        #expect(await h.controller.undo(first.id) == false)
        #expect(h.stub.requests.count == count)
        #expect(h.controller.pending?.id == second.id)
        #expect(await h.controller.undo(second.id))
        #expect(h.fake.current.usedWeight == 110)
        #expect(await h.controller.undo(second.id) == false)
        #expect(h.fake.current.usedWeight == 110)
        #expect(h.controller.pending == nil)
    }

    @Test func doubleTapSendsOneReversal() async throws {
        let h = try UndoHarness()
        let item = try await h.use()
        async let first = h.controller.undo(item.id)
        async let second = h.controller.undo(item.id)
        let results = await [first, second]
        #expect(results.filter { $0 }.count == 1)
        #expect(h.fake.current.usedWeight == 100)
        #expect(h.methods.filter { $0 == "PUT" }.count == 2)
    }

    @Test func noChangeClearsThePreviousUndo() async throws {
        let h = try UndoHarness()
        _ = try await h.use()
        _ = try await h.controller.use(h.fake.current, .weight(0), message: "No change.")
        #expect(h.controller.pending == nil)
    }

    @Test func expiresAndEarlierTimersDoNotClearNewerActions() async throws {
        let h = try UndoHarness()
        let first = try await h.use()
        let second = try await h.use()
        h.controller.expire(first.id)
        #expect(h.controller.pending?.id == second.id)
        h.clock.date = h.clock.date.addingTimeInterval(11)
        let count = h.stub.requests.count
        #expect(await h.controller.undo(second.id) == false)
        #expect(h.controller.pending == nil)
        #expect(h.stub.requests.count == count)
    }

    @Test func dismissRemovesTheUndo() async throws {
        let h = try UndoHarness()
        let item = try await h.use()
        h.controller.dismiss()
        #expect(h.controller.pending == nil)
        #expect(await h.controller.undo(item.id) == false)
    }

    @Test func changedSpoolIsNotOverwritten() async throws {
        let h = try UndoHarness()
        let updates = UndoUpdates()
        h.controller.onUpdate = { update in updates.receive(update) }
        let item = try await h.reweigh(840)
        h.fake.change(used: 350)
        #expect(await h.controller.undo(item.id) == false)
        #expect(h.fake.current.usedWeight == 350)
        #expect(updates.spools.last?.usedWeight == 350)
        #expect(h.controller.pending == nil)
        #expect(h.controller.failure != nil)
        #expect(!h.methods.contains("PATCH"))
    }

    @Test func failedReadBeforeUndoCanBeRetried() async throws {
        let h = try UndoHarness()
        let item = try await h.use()
        h.fake.fail("GET", .fail(.timedOut))
        #expect(await h.controller.undo(item.id) == false)
        #expect(h.controller.failure != nil)
        #expect(h.controller.pending?.id == item.id)
        #expect(h.fake.current.usedWeight == 125)
        #expect(await h.controller.undo(item.id))
        #expect(h.controller.failure == nil)
        #expect(h.fake.current.usedWeight == 100)
    }

    @Test func rejectedUndoRefreshesAndAllowsRetry() async throws {
        let h = try UndoHarness()
        let updates = UndoUpdates()
        h.controller.onUpdate = { update in updates.receive(update) }
        let item = try await h.reweigh(840)
        updates.spools = []
        h.fake.fail("PATCH", .json(400, #"{"message":"Refused"}"#))
        #expect(await h.controller.undo(item.id) == false)
        #expect(h.controller.failure?.contains("Refused") == true)
        #expect(h.controller.pending?.id == item.id)
        #expect(updates.spools.last?.usedWeight == 300)
        #expect(!h.controller.isBusy)
        #expect(await h.controller.undo(item.id))
        #expect(h.fake.current.usedWeight == 100)
    }

    @Test func ambiguousFailureRefreshesAndDoesNotRepeatTheUndo() async throws {
        let h = try UndoHarness()
        let updates = UndoUpdates()
        h.controller.onUpdate = { update in updates.receive(update) }
        let item = try await h.use()
        h.fake.fail("PUT", .fail(.timedOut), apply: true)
        #expect(await h.controller.undo(item.id) == false)
        #expect(updates.spools.last?.usedWeight == 100)
        #expect(h.controller.pending == nil)
        #expect(h.controller.failure != nil)
        #expect(await h.controller.undo(item.id) == false)
        #expect(h.fake.current.usedWeight == 100)
    }

    @Test func deletedSpoolRemovesLocalCopy() async throws {
        let h = try UndoHarness()
        let updates = UndoUpdates()
        h.controller.onUpdate = { update in updates.receive(update) }
        let item = try await h.use()
        h.fake.fail("GET", .json(404, #"{"message":"No spool found with id 1"}"#))
        #expect(await h.controller.undo(item.id) == false)
        #expect(updates.deleted == [1])
        #expect(h.controller.pending == nil)
        #expect(h.controller.failure != nil)
    }

    @Test func refreshFailureKeepsTheUndoResponsesSpool() async throws {
        let base = try UndoFakeServer()
        let counter = UndoCounter()
        let stub = StubServer { seen in
            if seen.method == "GET", counter.nextGet() == 3 {
                return .fail(.timedOut)
            }
            return base.handle(seen)
        }
        let controller = SpoolUndoController(client: stub.client(), automaticExpiration: false)
        let updates = UndoUpdates()
        controller.onUpdate = { update in updates.receive(update) }
        _ = try await controller.use(base.current, .weight(25), message: "Used.")
        let item = try #require(controller.pending)
        #expect(await controller.undo(item.id))
        #expect(updates.spools.last?.usedWeight == 100)
        #expect(controller.pending == nil)
        #expect(controller.failure?.contains("couldn't refresh") == true)
    }

    @Test func failedOriginalActionDoesNotOfferUndo() async throws {
        let h = try UndoHarness()
        _ = try await h.use()
        h.fake.fail("PUT", .json(400, #"{"message":"Refused"}"#))
        var failed = false
        do {
            _ = try await h.controller.use(h.fake.current, .weight(10), message: "Used.")
        } catch {
            failed = true
        }
        #expect(failed)
        #expect(h.controller.pending == nil)
        #expect(!h.controller.isBusy)
        #expect(h.fake.current.usedWeight == 125)
    }

    @Test func unexpectedResetIsNotSavedWithoutConfirmation() async throws {
        let h = try UndoHarness()
        let current = h.fake.current
        var shown = current
        shown.initialWeight = 1500
        var failed = false
        do {
            _ = try await h.controller.reweigh(shown, grossWeight: 1340,
                                               features: ServerFeatures(version: "0.27.1"),
                                               message: "Reweighed.")
        } catch {
            failed = error is DraftError
        }
        #expect(failed)
        #expect(h.methods == ["GET"])
        #expect(h.fake.current.usedWeight == 100)
        #expect(h.controller.pending == nil)
    }

    @Test func automaticTimerRemovesTheUndo() async throws {
        let fake = try UndoFakeServer()
        let stub = StubServer { seen in fake.handle(seen) }
        let controller = SpoolUndoController(client: stub.client())
        _ = try await controller.use(fake.current, .weight(10), message: "Used.", window: 0.01)
        #expect(controller.pending != nil)
        for _ in 0..<100 {
            if controller.pending == nil { break }
            try await Task.sleep(nanoseconds: 10_000_000)
        }
        #expect(controller.pending == nil)
    }

    @Test func failedInitialReadDoesNotSaveAnything() async throws {
        let h = try UndoHarness()
        h.fake.fail("GET", .fail(.notConnectedToInternet))
        var failed = false
        do {
            _ = try await h.controller.use(h.fake.current, .weight(10), message: "Used.")
        } catch {
            failed = true
        }
        #expect(failed)
        #expect(h.methods == ["GET"])
        #expect(h.controller.pending == nil)
    }
}

private final class UndoCounter: @unchecked Sendable {
    private let lock = NSLock()
    private var count = 0

    func nextGet() -> Int {
        lock.lock()
        defer { lock.unlock() }
        count += 1
        return count
    }
}
