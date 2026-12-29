// Spoolman for iOS. Copyright (c) 2026 Shikkie. Personal use and modification allowed;
// no redistribution of modified versions; revenue-generating use needs a license. See LICENSE.

import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
import Testing
@testable import SpoolmanKit

private func fixture(_ name: String) throws -> String {
    let url = Bundle.module.url(forResource: name, withExtension: "json", subdirectory: "Fixtures")!
    return try String(contentsOf: url, encoding: .utf8)
}

private func event(_ type: String, _ resource: String, payload: String, date: String = "2026-12-29T01:39:28.783768Z") -> String {
    #"{"type":"\#(type)","resource":"\#(resource)","date":"\#(date)","payload":\#(payload)}"#
}

@Suite struct SpoolmanEventTests {
    @Test func decodesSpoolEvents() throws {
        let spool = try fixture("spool")
        for type in ["added", "updated", "deleted"] {
            let decoded = try SpoolmanEvent.decode(event(type, "spool", payload: spool))
            guard case .spool(let kind, let value) = decoded else {
                Issue.record("not a spool event: \(decoded)")
                return
            }
            #expect(kind.rawValue == type)
            #expect(value == (try JSONDecoder().decode(Spool.self, from: Data(spool.utf8))))
        }
    }

    @Test func decodesFilamentVendorAndSettingEvents() throws {
        let filament = try SpoolmanEvent.decode(event("updated", "filament", payload: try fixture("filament")))
        guard case .filament(.updated, _) = filament else { Issue.record("\(filament)"); return }

        let vendor = try SpoolmanEvent.decode(event("added", "vendor", payload: try fixture("vendor_created")))
        guard case .vendor(.added, _) = vendor else { Issue.record("\(vendor)"); return }

        let setting = try SpoolmanEvent.decode(event(
            "updated", "setting",
            payload: #"{"key":"currency","setting":{"value":"\"USD\"","is_set":true,"type":"string"}}"#))
        guard case .setting(.updated, let change) = setting else { Issue.record("\(setting)"); return }
        #expect(change.key == "currency")
        #expect(LiveChange(event: setting) == .currency("USD"))
    }

    @Test func decodesHealthReplyAndUnknownResources() throws {
        #expect(try SpoolmanEvent.decode(#"{"status":"healthy"}"#) == .healthy)
        #expect(try SpoolmanEvent.decode(event("added", "tag_scan", payload: "{}"))
            == .unknown(resource: "tag_scan", type: "added"))
        #expect(try SpoolmanEvent.decode(event("scanned", "spool", payload: "{}"))
            == .unknown(resource: "spool", type: "scanned"))
        #expect(throws: SpoolmanError.self) { try SpoolmanEvent.decode("not json") }
        #expect(throws: SpoolmanError.self) { try SpoolmanEvent.decode(#"{"hello":"world"}"#) }
        #expect(throws: SpoolmanError.self) { try SpoolmanEvent.decode(event("updated", "spool", payload: "{}")) }
    }

    @Test func mapsEventsToChanges() throws {
        let spool = try JSONDecoder().decode(Spool.self, from: Data(try fixture("spool").utf8))
        #expect(LiveChange(event: .spool(.added, spool)) == .upsertSpool(spool))
        #expect(LiveChange(event: .spool(.updated, spool)) == .upsertSpool(spool))
        #expect(LiveChange(event: .spool(.deleted, spool)) == .removeSpool(spool.id))
        let filament = try JSONDecoder().decode(Filament.self, from: Data(try fixture("filament").utf8))
        #expect(LiveChange(event: .filament(.updated, filament)) == .reloadSpools)
        #expect(LiveChange(event: .healthy) == .none)
        #expect(LiveChange(event: .unknown(resource: "x", type: "added")) == .none)
    }

    @Test func websocketURLKeepsBasePathAndTrailingSlash() throws {
        let plain = SpoolmanClient(address: try ServerAddress("spoolman.example.com"))
        #expect(plain.eventsWebSocketURL.absoluteString == "ws://spoolman.example.com:7912/api/v1/")
        let secure = SpoolmanClient(address: try ServerAddress("https://spoolman.example.com/spoolman/api/v1"))
        #expect(secure.eventsWebSocketURL.absoluteString == "wss://spoolman.example.com/spoolman/api/v1/")
    }

    @Test func upgradeRequestCarriesProxyHeadersAndNoOrigin() throws {
        let address = try ServerAddress("https://spoolman.example.com")
        let none = SpoolmanClient(address: address).eventsWebSocketRequest()
        #expect(none.value(forHTTPHeaderField: "Origin") == nil)
        #expect(none.value(forHTTPHeaderField: "Authorization") == nil)

        let basic = ProxyCredentials.make(.basic(username: "user"), secret: "secret")
        let basicRequest = SpoolmanClient(address: address, credentials: { basic }).eventsWebSocketRequest()
        let expected = "Basic " + Data("user:secret".utf8).base64EncodedString()
        #expect(basicRequest.value(forHTTPHeaderField: "Authorization") == expected)
        #expect(basicRequest.url?.absoluteString.contains("secret") == false)
        #expect(basicRequest.value(forHTTPHeaderField: "Origin") == nil)

        let key = ProxyCredentials.make(.header(name: "X-Api-Key"), secret: "abc123")
        let keyRequest = SpoolmanClient(address: address, credentials: { key }).eventsWebSocketRequest()
        #expect(keyRequest.value(forHTTPHeaderField: "X-Api-Key") == "abc123")
    }

    @Test func backoffGrowsAndCaps() {
        let backoff = ReconnectBackoff(initial: 1, maximum: 30, multiplier: 2)
        #expect(backoff.delay(attempt: 0) == 1)
        #expect(backoff.delay(attempt: 1) == 2)
        #expect(backoff.delay(attempt: 3) == 8)
        #expect(backoff.delay(attempt: 10) == 30)
        #expect(backoff.delay(attempt: 1000) == 30)
    }
}

// MARK: - Fake transport

enum FakeError: Error { case closed, refused }

final class FakeChannel: WebSocketChannel, @unchecked Sendable {
    private let lock = NSLock()
    private var queue: [Result<String, Error>] = []
    private var waiter: CheckedContinuation<String, Error>?
    private(set) var closed = false

    func push(_ text: String) {
        lock.lock()
        if let waiter {
            self.waiter = nil
            lock.unlock()
            waiter.resume(returning: text)
            return
        }
        queue.append(.success(text))
        lock.unlock()
    }

    func drop() {
        lock.lock()
        closed = true
        if let waiter {
            self.waiter = nil
            lock.unlock()
            waiter.resume(throwing: FakeError.closed)
            return
        }
        queue.append(.failure(FakeError.closed))
        lock.unlock()
    }

    func receive() async throws -> String {
        try await withCheckedThrowingContinuation { continuation in
            lock.lock()
            if !queue.isEmpty {
                let next = queue.removeFirst()
                lock.unlock()
                continuation.resume(with: next)
                return
            }
            if closed {
                lock.unlock()
                continuation.resume(throwing: FakeError.closed)
                return
            }
            waiter = continuation
            lock.unlock()
        }
    }

    func close() { drop() }
}

final class FakeTransport: WebSocketTransport, @unchecked Sendable {
    private let lock = NSLock()
    /// true: the connection opens; false: it is refused.
    private var plan: [Bool]
    private(set) var channels: [FakeChannel] = []
    private(set) var requests: [URLRequest] = []

    init(plan: [Bool]) { self.plan = plan }

    var connectCount: Int {
        lock.lock(); defer { lock.unlock() }
        return requests.count
    }

    func channel(_ index: Int) -> FakeChannel? {
        lock.lock(); defer { lock.unlock() }
        return index < channels.count ? channels[index] : nil
    }

    func connect(_ request: URLRequest) async throws -> any WebSocketChannel {
        lock.lock(); defer { lock.unlock() }
        requests.append(request)
        let opens = plan.isEmpty ? true : plan.removeFirst()
        guard opens else { throw FakeError.refused }
        let channel = FakeChannel()
        channels.append(channel)
        return channel
    }
}

final class Recorder: @unchecked Sendable {
    private let lock = NSLock()
    private var items: [LiveUpdate] = []
    private var delays: [TimeInterval] = []

    func add(_ update: LiveUpdate) {
        lock.lock(); items.append(update); lock.unlock()
    }

    func addDelay(_ delay: TimeInterval) {
        lock.lock(); delays.append(delay); lock.unlock()
    }

    var updates: [LiveUpdate] {
        lock.lock(); defer { lock.unlock() }
        return items
    }

    var slept: [TimeInterval] {
        lock.lock(); defer { lock.unlock() }
        return delays
    }
}

/// Polls until the condition holds or about five seconds pass.
func waitUntil(_ condition: @Sendable () -> Bool) async {
    for _ in 0..<500 {
        if condition() { return }
        try? await Task.sleep(nanoseconds: 10_000_000)
    }
}

@Suite struct LiveUpdatesTests {
    @Test func reportsEventsAndReconnectsWithBackoff() async throws {
        let transport = FakeTransport(plan: [false, false, true, true])
        let recorder = Recorder()
        let client = SpoolmanClient(address: try ServerAddress("spoolman.example.com"))
        let live = LiveUpdates(client: client, transport: transport,
                               backoff: ReconnectBackoff(initial: 1, maximum: 30, multiplier: 2)) { delay in
            recorder.addDelay(delay)
        }
        let spool = try fixture("spool")
        let task = Task { await live.run { recorder.add($0) } }

        await waitUntil { transport.channel(0) != nil }
        let first = try #require(transport.channel(0))
        first.push(event("added", "spool", payload: spool))
        first.push("garbage that is not json")
        first.push(#"{"status":"healthy"}"#)
        first.push(event("deleted", "spool", payload: spool))
        await waitUntil { recorder.updates.count >= 4 }
        first.drop()

        await waitUntil { transport.channel(1) != nil }
        let second = try #require(transport.channel(1))
        second.push(event("updated", "spool", payload: spool))
        await waitUntil { recorder.updates.count >= 6 }
        await live.stop()
        task.cancel()
        await task.value

        let updates = recorder.updates
        #expect(updates.first == .disconnected)  // the first two attempts are refused
        #expect(updates.contains(.disconnected))
        let events = updates.compactMap { update -> SpoolmanEvent? in
            if case .event(let event) = update { return event }
            return nil
        }
        #expect(events.count == 4)
        #expect(events[0].type == .added)
        #expect(events[1] == .healthy)
        #expect(events[2].type == .deleted)
        #expect(events[3].type == .updated)
        // Two refused connections back off 1 s then 2 s; after a connection that delivered
        // messages, the next drop starts again at 1 s.
        #expect(Array(recorder.slept.prefix(3)) == [1, 2, 1])
        #expect(transport.requests.allSatisfy { $0.url?.scheme == "ws" })
    }

    @Test func stopEndsTheLoopAndClosesTheSocket() async throws {
        let transport = FakeTransport(plan: [true])
        let recorder = Recorder()
        let client = SpoolmanClient(address: try ServerAddress("spoolman.example.com"))
        let live = LiveUpdates(client: client, transport: transport) { _ in }
        let task = Task { await live.run { recorder.add($0) } }
        await waitUntil { transport.channel(0) != nil && recorder.updates == [.connected] }
        await live.stop()
        await task.value
        #expect(transport.channel(0)?.closed == true)
        #expect(recorder.updates == [.connected])
        #expect(transport.connectCount == 1)
    }
}
