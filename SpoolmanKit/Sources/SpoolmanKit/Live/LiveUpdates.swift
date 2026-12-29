// Spoolman for iOS. Copyright (c) 2026 Shikkie. Personal use and modification allowed;
// no redistribution of modified versions; revenue-generating use needs a license. See LICENSE.

import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// Waits between reconnect attempts: `initial`, then multiplied by `multiplier` each time, up
/// to `maximum`. Reset after a connection that delivered at least one message.
public struct ReconnectBackoff: Hashable, Sendable {
    public var initial: TimeInterval
    public var maximum: TimeInterval
    public var multiplier: Double

    public init(initial: TimeInterval = 1, maximum: TimeInterval = 30, multiplier: Double = 2) {
        self.initial = initial
        self.maximum = maximum
        self.multiplier = multiplier
    }

    /// Delay before retry number `attempt` (0 is the first retry).
    public func delay(attempt: Int) -> TimeInterval {
        guard attempt > 0 else { return min(initial, maximum) }
        let grown = initial * pow(multiplier, Double(attempt))
        return min(grown.isFinite ? grown : maximum, maximum)
    }
}

/// What the live-update loop reports.
public enum LiveUpdate: Hashable, Sendable {
    /// The websocket is open. Sent on the first connection and after every reconnect; events
    /// that happened while disconnected are lost, so reload.
    case connected
    case event(SpoolmanEvent)
    /// The websocket dropped or could not be opened. The loop keeps retrying with backoff.
    case disconnected
}

/// Keeps a websocket to Spoolman's root event stream open and reconnects with backoff.
///
/// `run` connects, reports `.connected`, then reports each decoded event until the socket
/// drops; then it reports `.disconnected`, waits, and tries again. It returns when its task is
/// cancelled or `stop()` is called. Failures are quiet: pull to refresh stays the fallback.
public actor LiveUpdates {
    private let request: URLRequest
    private let transport: any WebSocketTransport
    private let backoff: ReconnectBackoff
    private let sleep: @Sendable (TimeInterval) async throws -> Void
    private var channel: (any WebSocketChannel)?
    private var stopped = false

    public init(client: SpoolmanClient,
                transport: any WebSocketTransport = URLSessionWebSocketTransport(),
                backoff: ReconnectBackoff = ReconnectBackoff(),
                sleep: @escaping @Sendable (TimeInterval) async throws -> Void = { seconds in
                    try await Task.sleep(nanoseconds: UInt64(max(0, seconds) * 1_000_000_000))
                }) {
        self.request = client.eventsWebSocketRequest()
        self.transport = transport
        self.backoff = backoff
        self.sleep = sleep
    }

    /// Runs until cancelled or stopped, passing each update to `handler` in order.
    public func run(_ handler: @Sendable (LiveUpdate) async -> Void) async {
        stopped = false
        var attempt = 0
        while !stopped, !Task.isCancelled {
            var receivedAny = false
            do {
                let opened = try await transport.connect(request)
                if stopped || Task.isCancelled {
                    opened.close()
                    break
                }
                channel = opened
                await handler(.connected)
                while !stopped, !Task.isCancelled {
                    let text = try await opened.receive()
                    receivedAny = true
                    // A frame that is not an event is skipped; it does not drop the socket.
                    if let event = try? SpoolmanEvent.decode(text) {
                        await handler(.event(event))
                    }
                }
                opened.close()
            } catch {
                channel?.close()
            }
            channel = nil
            if stopped || Task.isCancelled { break }
            await handler(.disconnected)
            if receivedAny { attempt = 0 }
            let delay = backoff.delay(attempt: attempt)
            attempt += 1
            do {
                try await sleep(delay)
            } catch {
                break
            }
        }
        channel?.close()
        channel = nil
    }

    /// Stops the loop and closes the socket. `run` can be called again afterwards.
    public func stop() {
        stopped = true
        channel?.close()
        channel = nil
    }
}
