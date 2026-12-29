// Spoolman for iOS. Copyright (c) 2026 Shikkie. Personal use and modification allowed;
// no redistribution of modified versions; revenue-generating use needs a license. See LICENSE.

import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// One open websocket. Tests use a fake; the app uses `URLSessionWebSocketTransport`.
public protocol WebSocketChannel: Sendable {
    /// The next text frame. Binary frames come back as text when they are UTF-8.
    /// Throws when the socket closes or fails.
    func receive() async throws -> String
    /// Closes the socket. A pending `receive()` then throws.
    func close()
}

/// Opens websocket connections. Behind a protocol so the live-update loop can be tested on
/// Linux without a network.
public protocol WebSocketTransport: Sendable {
    /// Opens `request` (a `ws` or `wss` URL with the upgrade headers) and returns once the
    /// handshake has finished, or throws if it was refused.
    func connect(_ request: URLRequest) async throws -> any WebSocketChannel
}

extension SpoolmanClient {
    /// The root websocket, `<base>/api/v1/`, which carries every spool, filament, vendor, and
    /// setting event. Spoolman 0.27 refuses the same path without the trailing slash.
    public var eventsWebSocketURL: URL {
        var components = URLComponents(url: address.apiURL, resolvingAgainstBaseURL: false)!
        components.scheme = address.isHTTPS ? "wss" : "ws"
        var path = components.percentEncodedPath
        if !path.hasSuffix("/") { path += "/" }
        components.percentEncodedPath = path
        return components.url!
    }

    /// The upgrade request for the root websocket.
    ///
    /// The proxy credential, when set, goes in its header exactly as on REST requests, so a
    /// reverse proxy that checks every request lets the upgrade through. No `Origin` header is
    /// sent: Spoolman trusts a handshake without one (non-browser clients), and refuses
    /// browser origins it does not trust.
    public func eventsWebSocketRequest() -> URLRequest {
        var request = URLRequest(url: eventsWebSocketURL)
        request.setValue(userAgent, forHTTPHeaderField: "User-Agent")
        if let credentials = credentials() {
            request.setValue(credentials.value, forHTTPHeaderField: credentials.name)
        }
        return request
    }
}

/// `URLSessionWebSocketTask` transport.
///
/// Uses an ephemeral session with the same rules as the REST client: no cookies, no stored
/// credentials, and no redirects, so a proxy credential never travels to another host.
public final class URLSessionWebSocketTransport: WebSocketTransport, @unchecked Sendable {
    private let session: URLSession

    public init(timeout: TimeInterval = 20) {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.httpCookieStorage = nil
        configuration.httpShouldSetCookies = false
        configuration.urlCredentialStorage = nil
        configuration.urlCache = nil
        configuration.timeoutIntervalForRequest = timeout
        session = URLSession(configuration: configuration, delegate: NoRedirects(), delegateQueue: nil)
    }

    public func connect(_ request: URLRequest) async throws -> any WebSocketChannel {
        let task = session.webSocketTask(with: request)
        task.resume()
        let channel = URLSessionChannel(task: task)
        // The task does not report the handshake separately, so confirm it with a ping. A
        // refused upgrade (a proxy's 401, a rejected origin) fails here instead of looking
        // connected until the first event.
        do {
            try await channel.ping()
        } catch {
            task.cancel(with: .goingAway, reason: nil)
            throw error
        }
        return channel
    }
}

final class URLSessionChannel: WebSocketChannel, @unchecked Sendable {
    private let task: URLSessionWebSocketTask

    init(task: URLSessionWebSocketTask) {
        self.task = task
    }

    func ping() async throws {
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            task.sendPing { error in
                if let error { continuation.resume(throwing: error) } else { continuation.resume() }
            }
        }
    }

    func receive() async throws -> String {
        while true {
            switch try await task.receive() {
            case .string(let text):
                return text
            case .data(let data):
                return String(decoding: data, as: UTF8.self)
            @unknown default:
                continue
            }
        }
    }

    func close() {
        task.cancel(with: .goingAway, reason: nil)
    }
}
