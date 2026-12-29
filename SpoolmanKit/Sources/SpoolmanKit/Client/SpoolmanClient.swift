// Spoolman for iOS. Copyright (c) 2026 Shikkie. Personal use and modification allowed;
// no redistribution of modified versions; revenue-generating use needs a license. See LICENSE.

import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// A list response plus Spoolman's `X-Total-Count` header.
public struct ListPage<Item: Sendable & Hashable>: Hashable, Sendable {
    public var items: [Item]
    public var totalCount: Int?

    public init(items: [Item], totalCount: Int?) {
        self.items = items
        self.totalCount = totalCount
    }
}

/// Query for `GET /spool`. Every filter is optional.
public struct SpoolQuery: Hashable, Sendable {
    public var allowArchived = false
    public var filamentIDs: [Int] = []
    public var vendorIDs: [Int] = []
    /// Partial, case-insensitive.
    public var material: String?
    public var location: String?
    public var lotNumber: String?
    /// Spoolman `sort`: `"id:desc"`, `"remaining_weight:asc"`, `"filament.name:asc,id:desc"`.
    public var sort: String?
    public var limit: Int?
    public var offset: Int?

    public init(allowArchived: Bool = false, sort: String? = nil) {
        self.allowArchived = allowArchived
        self.sort = sort
    }

    var items: [URLQueryItem] {
        var items: [URLQueryItem] = []
        if allowArchived { items.append(URLQueryItem(name: "allow_archived", value: "true")) }
        if !filamentIDs.isEmpty {
            items.append(URLQueryItem(name: "filament.id", value: filamentIDs.map(String.init).joined(separator: ",")))
        }
        if !vendorIDs.isEmpty {
            items.append(URLQueryItem(name: "filament.vendor.id", value: vendorIDs.map(String.init).joined(separator: ",")))
        }
        if let material, !material.isEmpty { items.append(URLQueryItem(name: "filament.material", value: material)) }
        if let location, !location.isEmpty { items.append(URLQueryItem(name: "location", value: location)) }
        if let lotNumber, !lotNumber.isEmpty { items.append(URLQueryItem(name: "lot_nr", value: lotNumber)) }
        if let sort, !sort.isEmpty { items.append(URLQueryItem(name: "sort", value: sort)) }
        if let limit { items.append(URLQueryItem(name: "limit", value: String(max(1, limit)))) }
        if let offset { items.append(URLQueryItem(name: "offset", value: String(max(0, offset)))) }
        return items
    }
}

/// Query for `GET /filament`.
public struct FilamentQuery: Hashable, Sendable {
    public var vendorIDs: [Int] = []
    public var name: String?
    public var material: String?
    public var sort: String?

    public init(sort: String? = nil) { self.sort = sort }

    var items: [URLQueryItem] {
        var items: [URLQueryItem] = []
        if !vendorIDs.isEmpty {
            items.append(URLQueryItem(name: "vendor.id", value: vendorIDs.map(String.init).joined(separator: ",")))
        }
        if let name, !name.isEmpty { items.append(URLQueryItem(name: "name", value: name)) }
        if let material, !material.isEmpty { items.append(URLQueryItem(name: "material", value: material)) }
        if let sort, !sort.isEmpty { items.append(URLQueryItem(name: "sort", value: sort)) }
        return items
    }
}

/// REST client for one Spoolman. Thread-safe; share one per server.
///
/// Every request goes to `<base>/api/v1/...` with `Accept: application/json`. Proxy credentials,
/// when set, are added as a header on each request and nowhere else. Redirects are not followed,
/// so a credential header never travels to another host and a proxy's sign-in redirect shows as
/// "needs credentials". The client never logs requests or bodies.
public final class SpoolmanClient: Sendable {
    public let address: ServerAddress
    let credentials: CredentialsProvider
    let session: URLSession
    let userAgent: String

    public init(address: ServerAddress, credentials: @escaping CredentialsProvider = { nil },
                session: URLSession = SpoolmanClient.makeSession(),
                userAgent: String = "Spoolman-iOS/\(SpoolmanKit.version)") {
        self.address = address
        self.credentials = credentials
        self.session = session
        self.userAgent = userAgent
    }

    /// An ephemeral session: no cookies and no URL cache, so nothing lands on disk, and no
    /// redirects.
    public static func makeSession(protocolClasses: [AnyClass] = [], timeout: TimeInterval = 20) -> URLSession {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.httpCookieStorage = nil
        configuration.httpShouldSetCookies = false
        configuration.urlCredentialStorage = nil
        configuration.urlCache = nil
        configuration.requestCachePolicy = .reloadIgnoringLocalCacheData
        configuration.timeoutIntervalForRequest = timeout
        configuration.timeoutIntervalForResource = 120
        if !protocolClasses.isEmpty {
            configuration.protocolClasses = protocolClasses + (configuration.protocolClasses ?? [])
        }
        return URLSession(configuration: configuration, delegate: NoRedirects(), delegateQueue: nil)
    }

    // MARK: Server

    /// `GET /info`: version, database, update check.
    public func info() async throws -> ServerInfo {
        do {
            return try await get(["info"])
        } catch SpoolmanError.decoding {
            throw SpoolmanError.notSpoolman
        }
    }

    /// `GET /health`.
    public func health() async throws -> HealthCheck {
        try await get(["health"])
    }

    /// `GET /setting/currency`: the currency code prices are in, or an empty string when the
    /// server's setting is missing or invalid. Spoolman itself defaults to EUR.
    public func currency() async throws -> String {
        try await resolvedCurrency() ?? ""
    }

    // MARK: Spools

    public func spools(_ query: SpoolQuery = SpoolQuery()) async throws -> ListPage<Spool> {
        try await list(["spool"], query: query.items)
    }

    public func spool(_ id: Int) async throws -> Spool {
        try await get(["spool", String(id)])
    }

    public func createSpool(_ body: SpoolCreate) async throws -> Spool {
        try await send("POST", ["spool"], json: body)
    }

    public func updateSpool(_ id: Int, _ patch: SpoolPatch) async throws -> Spool {
        try await send("PATCH", ["spool", String(id)], json: patch)
    }

    public func setArchived(_ id: Int, _ archived: Bool) async throws -> Spool {
        try await updateSpool(id, .archive(archived))
    }

    /// Permanent. Archive instead to keep the history.
    public func deleteSpool(_ id: Int) async throws {
        _ = try await perform(request("DELETE", ["spool", String(id)]))
    }

    /// `PUT /spool/{id}/use`: grams or millimetres used (negative puts filament back).
    public func use(_ id: Int, _ use: SpoolUse) async throws -> Spool {
        try await send("PUT", ["spool", String(id), "use"], json: use)
    }

    /// `PUT /spool/{id}/measure`: the gross weight on the scale, in grams.
    public func measure(_ id: Int, grossWeight: Double) async throws -> Spool {
        try await send("PUT", ["spool", String(id), "measure"], json: SpoolMeasure(weight: grossWeight))
    }

    // MARK: Filaments and vendors

    public func filaments(_ query: FilamentQuery = FilamentQuery()) async throws -> ListPage<Filament> {
        try await list(["filament"], query: query.items)
    }

    public func filament(_ id: Int) async throws -> Filament {
        try await get(["filament", String(id)])
    }

    public func createFilament(_ body: FilamentCreate) async throws -> Filament {
        try await send("POST", ["filament"], json: body)
    }

    public func vendors(sort: String? = "name:asc") async throws -> ListPage<Vendor> {
        try await list(["vendor"], query: sort.map { [URLQueryItem(name: "sort", value: $0)] } ?? [])
    }

    public func vendor(_ id: Int) async throws -> Vendor {
        try await get(["vendor", String(id)])
    }

    public func createVendor(_ body: VendorCreate) async throws -> Vendor {
        try await send("POST", ["vendor"], json: body)
    }

    /// Changes a filament's extra fields (merged per key).
    public func updateFilament(_ id: Int, extra: [String: ExtraChange]) async throws -> Filament {
        try await send("PATCH", ["filament", String(id)], json: ExtraPatch(extra))
    }

    /// Changes a vendor's extra fields (merged per key).
    public func updateVendor(_ id: Int, extra: [String: ExtraChange]) async throws -> Vendor {
        try await send("PATCH", ["vendor", String(id)], json: ExtraPatch(extra))
    }

    // MARK: Suggestions and fields

    /// Distinct filament materials (`GET /material`).
    public func materials() async throws -> [String] {
        try await get(["material"])
    }

    /// Distinct spool locations (`GET /location`).
    public func locations() async throws -> [String] {
        try await get(["location"])
    }

    /// Distinct lot numbers (`GET /lot-number`).
    public func lotNumbers() async throws -> [String] {
        try await get(["lot-number"])
    }

    /// Extra fields defined for `spool`, `filament`, or `vendor`.
    public func extraFields(_ entity: String) async throws -> [ExtraField] {
        try await get(["field", entity])
    }

    // MARK: Plumbing

    func get<T: Decodable>(_ segments: [String], query: [URLQueryItem] = []) async throws -> T {
        let (data, _) = try await perform(request("GET", segments, query: query))
        return try decode(T.self, from: data)
    }

    func list<T: Decodable & Sendable & Hashable>(_ segments: [String], query: [URLQueryItem]) async throws -> ListPage<T> {
        let (data, headers) = try await perform(request("GET", segments, query: query))
        let items = try decode([T].self, from: data)
        let total = headers.first { $0.key.lowercased() == "x-total-count" }.flatMap { Int($0.value) }
        return ListPage(items: items, totalCount: total)
    }

    func send<T: Decodable>(_ method: String, _ segments: [String], json: some Encodable) async throws -> T {
        var request = request(method, segments)
        do {
            request.httpBody = try JSONEncoder().encode(json)
        } catch {
            throw SpoolmanError.validation("could not encode the request")
        }
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        let (data, _) = try await perform(request)
        return try decode(T.self, from: data)
    }

    func request(_ method: String, _ segments: [String], query: [URLQueryItem] = []) -> URLRequest {
        var request = URLRequest(url: address.url(segments, query: query))
        request.httpMethod = method
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.setValue(userAgent, forHTTPHeaderField: "User-Agent")
        if let credentials = credentials() {
            request.setValue(credentials.value, forHTTPHeaderField: credentials.name)
        }
        return request
    }

    func perform(_ request: URLRequest) async throws -> (Data, [String: String]) {
        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await session.data(for: request)
        } catch {
            throw SpoolmanError.from(transport: error)
        }
        guard let http = response as? HTTPURLResponse else {
            throw SpoolmanError.unreachable("No HTTP response.")
        }
        var headers: [String: String] = [:]
        for (key, value) in http.allHeaderFields {
            if let key = key as? String, let value = value as? String { headers[key] = value }
        }
        let contentType = headers.first { $0.key.lowercased() == "content-type" }?.value.lowercased() ?? ""
        let isHTML = contentType.contains("text/html") || Self.looksLikeHTML(data)
        guard (200..<300).contains(http.statusCode) else {
            throw SpoolmanError.from(status: http.statusCode, body: data, isHTML: isHTML)
        }
        if isHTML {
            // A 200 web page for an API call: a proxy's sign-in page, or not Spoolman at all.
            throw Self.looksLikeSignIn(data) ? SpoolmanError.needsCredentials : SpoolmanError.notSpoolman
        }
        return (data, headers)
    }

    func decode<T: Decodable>(_ type: T.Type, from data: Data) throws -> T {
        do {
            return try JSONDecoder().decode(type, from: data)
        } catch {
            throw SpoolmanError.decoding(String(describing: type))
        }
    }

    static func looksLikeHTML(_ data: Data) -> Bool {
        let head = String(decoding: data.prefix(256), as: UTF8.self)
            .trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return head.hasPrefix("<!doctype html") || head.hasPrefix("<html")
    }

    static func looksLikeSignIn(_ data: Data) -> Bool {
        let text = String(decoding: data.prefix(64 * 1024), as: UTF8.self).lowercased()
        return ["type=\"password\"", "type='password'", "sign in", "log in", "login", "authelia",
                "authentik", "oauth2", "cloudflare access"].contains { text.contains($0) }
    }
}

/// Refuses every redirect, so the 3xx itself comes back to the client, and never answers an
/// HTTP auth challenge (a proxy's `WWW-Authenticate`), so the 401 comes back too. The app sends
/// its own credentials up front instead; URLSession never sees or stores them.
final class NoRedirects: NSObject, URLSessionTaskDelegate, @unchecked Sendable {
    func urlSession(_ session: URLSession, task: URLSessionTask,
                    willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest,
                    completionHandler: @escaping @Sendable (URLRequest?) -> Void) {
        completionHandler(nil)
    }

    func urlSession(_ session: URLSession, task: URLSessionTask,
                    didReceive challenge: URLAuthenticationChallenge,
                    completionHandler: @escaping @Sendable (URLSession.AuthChallengeDisposition, URLCredential?) -> Void) {
        // Server trust and everything else: the system's normal handling, with no stored
        // credential, so an unanswered Basic or Digest challenge ends in its 401.
        completionHandler(.performDefaultHandling, nil)
    }
}
