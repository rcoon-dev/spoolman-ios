// Spoolman for iOS. Copyright (c) 2026 Shikkie. Personal use and modification allowed;
// no redistribution of modified versions; revenue-generating use needs a license. See LICENSE.

import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
@testable import SpoolmanKit

/// A fake Spoolman for one test. Each stub gets its own host name, so tests can run in parallel.
final class StubServer: @unchecked Sendable {
    struct Seen: Sendable {
        var method: String
        var target: String
        var headers: [String: String]
        var body: Data
        var timeout: TimeInterval
    }

    enum Reply: Sendable {
        case json(Int, String)
        /// JSON with extra response headers.
        case jsonHeaders(Int, String, [String: String])
        case data(Int, Data)
        /// A body with an explicit content type (HTML pages from proxies).
        case typed(Int, String, String)
        /// A redirect to another URL.
        case redirect(Int, String)
        case fail(URLError.Code)
        /// Body delivered in pieces (streaming tests).
        case chunks(Int, [Data])
    }

    let host = "stub-\(UUID().uuidString.lowercased()).test"
    private let lock = NSLock()
    private var handler: @Sendable (Seen) -> Reply
    private(set) var seenRequests: [Seen] = []

    init(_ handler: @escaping @Sendable (Seen) -> Reply) {
        self.handler = handler
        StubRegistry.shared.add(self)
    }

    deinit {
        StubRegistry.shared.remove(host)
    }

    var baseURL: URL { URL(string: "http://\(host):7912")! }

    var requests: [Seen] {
        lock.lock()
        defer { lock.unlock() }
        return seenRequests
    }

    func client(credentials: ProxyCredentials? = nil, path: String = "") -> SpoolmanClient {
        SpoolmanClient(
            address: try! ServerAddress(baseURL.absoluteString + path),
            credentials: { credentials },
            session: SpoolmanClient.makeSession(protocolClasses: [StubProtocol.self]),
            userAgent: "SpoolmanKitTests"
        )
    }

    func respond(to seen: Seen) -> Reply {
        lock.lock()
        seenRequests.append(seen)
        let handler = handler
        lock.unlock()
        return handler(seen)
    }
}

final class StubRegistry: @unchecked Sendable {
    static let shared = StubRegistry()
    private let lock = NSLock()
    private var servers: [String: Weak] = [:]

    struct Weak {
        weak var server: StubServer?
    }

    func add(_ server: StubServer) {
        lock.lock()
        servers[server.host] = Weak(server: server)
        lock.unlock()
    }

    func remove(_ host: String) {
        lock.lock()
        servers[host] = nil
        lock.unlock()
    }

    func server(for host: String) -> StubServer? {
        lock.lock()
        defer { lock.unlock() }
        return servers[host]?.server
    }
}

final class StubProtocol: URLProtocol, @unchecked Sendable {
    override class func canInit(with request: URLRequest) -> Bool {
        request.url?.host?.hasSuffix(".test") == true
    }

    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        guard let url = request.url, let host = url.host, let server = StubRegistry.shared.server(for: host) else {
            client?.urlProtocol(self, didFailWithError: URLError(.cannotFindHost))
            return
        }
        let components = URLComponents(url: url, resolvingAgainstBaseURL: false)
        var target = components?.percentEncodedPath ?? url.path
        if let query = components?.percentEncodedQuery {
            target += "?" + query
        }
        let seen = StubServer.Seen(
            method: request.httpMethod ?? "GET",
            target: target,
            headers: request.allHTTPHeaderFields ?? [:],
            body: Self.body(of: request),
            timeout: request.timeoutInterval
        )
        let reply = server.respond(to: seen)
        switch reply {
        case let .fail(code):
            client?.urlProtocol(self, didFailWithError: URLError(code))
            return
        case let .json(status, text):
            finish(status, Data(text.utf8))
        case let .jsonHeaders(status, text, headers):
            finish(status, Data(text.utf8), headers: headers)
        case let .data(status, data):
            finish(status, data)
        case let .typed(status, contentType, text):
            finish(status, Data(text.utf8), headers: ["Content-Type": contentType])
        case let .redirect(status, location):
            let response = HTTPURLResponse(
                url: request.url!, statusCode: status, httpVersion: "HTTP/1.1",
                headerFields: ["Location": location, "Content-Length": "0"]
            )!
            client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
            client?.urlProtocolDidFinishLoading(self)
        case let .chunks(status, pieces):
            let response = HTTPURLResponse(
                url: request.url!, statusCode: status, httpVersion: "HTTP/1.1",
                headerFields: ["Content-Type": "application/x-ndjson"]
            )!
            client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
            for piece in pieces {
                client?.urlProtocol(self, didLoad: piece)
            }
            client?.urlProtocolDidFinishLoading(self)
        }
    }

    private func finish(_ status: Int, _ data: Data, headers: [String: String] = [:]) {
        let fields = headers.merging(["Content-Type": "application/json"]) { first, _ in first }
        let response = HTTPURLResponse(
            url: request.url!, statusCode: status, httpVersion: "HTTP/1.1", headerFields: fields
        )!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: data)
        client?.urlProtocolDidFinishLoading(self)
    }

    override func stopLoading() {}

    /// URLSession moves the body into a stream before it reaches a URLProtocol.
    private static func body(of request: URLRequest) -> Data {
        if let body = request.httpBody { return body }
        guard let stream = request.httpBodyStream else { return Data() }
        stream.open()
        defer { stream.close() }
        var data = Data()
        var buffer = [UInt8](repeating: 0, count: 4096)
        while stream.hasBytesAvailable {
            let count = stream.read(&buffer, maxLength: buffer.count)
            if count <= 0 { break }
            data.append(buffer, count: count)
        }
        return data
    }
}
