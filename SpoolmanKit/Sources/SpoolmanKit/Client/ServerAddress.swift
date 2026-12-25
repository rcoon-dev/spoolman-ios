// Spoolman for iOS. Copyright (c) 2026 Shikkie. Personal use and modification allowed;
// no redistribution of modified versions; revenue-generating use needs a license. See LICENSE.

import Foundation

/// Where a Spoolman lives: scheme, host, port, and an optional base path (`SPOOLMAN_BASE_PATH`,
/// or a reverse proxy at `/spoolman`). Query, fragment, and credentials are stripped, and a pasted
/// `/api/v1` (or `/api/v1/docs`) suffix is removed, since the client adds it.
public struct ServerAddress: Hashable, Sendable, Codable, CustomStringConvertible {
    public let baseURL: URL

    public enum Problem: Error, Equatable, Sendable {
        case empty
        case notHTTP
        case noHost
        case hasCredentials
    }

    /// Accepts `host`, `host:port`, `http(s)://host[:port][/base]`.
    ///
    /// A bare host gets `http://` and Spoolman's default port, 7912. An explicit URL keeps its
    /// port, so `https://spoolman.example.com` stays on 443.
    public init(_ text: String) throws {
        var raw = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !raw.isEmpty else { throw Problem.empty }
        let bare = !raw.contains("://")
        if bare { raw = "http://" + raw }
        guard var components = URLComponents(string: raw) else { throw Problem.noHost }
        guard let scheme = components.scheme?.lowercased(), scheme == "http" || scheme == "https"
        else { throw Problem.notHTTP }
        guard let host = components.host, !host.isEmpty else { throw Problem.noHost }
        guard components.user == nil, components.password == nil else {
            throw Problem.hasCredentials
        }
        components.scheme = scheme
        components.host = host.lowercased()
        if bare, components.port == nil { components.port = SpoolmanKit.defaultPort }
        components.query = nil
        components.fragment = nil
        var path = components.percentEncodedPath
        while path.hasSuffix("/") { path.removeLast() }
        for suffix in ["/api/v1/docs", "/api/v1/redoc", "/api/v1"] where path.lowercased().hasSuffix(suffix) {
            path.removeLast(suffix.count)
            break
        }
        while path.hasSuffix("/") { path.removeLast() }
        components.percentEncodedPath = path
        guard let url = components.url else { throw Problem.noHost }
        baseURL = url
    }

    public var isHTTPS: Bool { baseURL.scheme == "https" }
    public var host: String { baseURL.host ?? "" }

    /// The web UI, for "Open in Safari".
    public var webURL: URL { baseURL }

    /// `<base>/api/v1`.
    public var apiURL: URL { url([]) }

    /// `host:port/base`, for compact display.
    public var description: String {
        var text = host
        if let port = baseURL.port { text += ":\(port)" }
        let path = baseURL.path
        if !path.isEmpty, path != "/" { text += path }
        return text
    }

    /// `{base}/api/v1/{segments…}` with each segment percent-encoded.
    public func url(_ segments: [String], query: [URLQueryItem] = []) -> URL {
        var components = URLComponents(url: baseURL, resolvingAgainstBaseURL: false)!
        var path = components.percentEncodedPath + SpoolmanKit.apiPath
        for segment in segments {
            path += "/"
                + (segment.addingPercentEncoding(withAllowedCharacters: Self.segmentAllowed)
                    ?? segment)
        }
        components.percentEncodedPath = path
        if !query.isEmpty {
            components.queryItems = query
            // `+` is a space in form decoding; keep it literal.
            components.percentEncodedQuery = components.percentEncodedQuery?
                .replacingOccurrences(of: "+", with: "%2B")
        }
        return components.url!
    }

    private static let segmentAllowed: CharacterSet = {
        var set = CharacterSet.urlPathAllowed
        set.remove(charactersIn: "/?#;")
        return set
    }()
}

extension ServerAddress {
    /// Stored as the URL string, and validated again when read.
    public init(from decoder: Decoder) throws {
        let text = try decoder.singleValueContainer().decode(String.self)
        do {
            try self.init(text)
        } catch {
            throw DecodingError.dataCorrupted(
                .init(codingPath: decoder.codingPath, debugDescription: "not a server address"))
        }
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(baseURL.absoluteString)
    }
}
