// Spoolman for iOS. Copyright (c) 2026 Shikkie. Personal use and modification allowed;
// no redistribution of modified versions; revenue-generating use needs a license. See LICENSE.

import Foundation

/// How a server authenticates to a reverse proxy in front of Spoolman. Spoolman itself has no
/// login. The non-secret part (kind, user name, header name) is stored with the server; the secret
/// (password or header value) is only in the Keychain.
public enum ProxyAuth: Codable, Hashable, Sendable {
    case none
    /// HTTP Basic: `Authorization: Basic base64(user:password)`.
    case basic(username: String)
    /// One header, e.g. `Authorization: Bearer …`, `X-Api-Key: …`.
    case header(name: String)

    public var label: String {
        switch self {
        case .none: return "None"
        case .basic: return "HTTP Basic"
        case .header(let name): return "Header \(name)"
        }
    }

    public var needsSecret: Bool { self != .none }

    /// Header names that would break requests or that the app sets itself.
    static let reservedHeaders: Set<String> = [
        "host", "accept", "content-type", "content-length", "connection", "transfer-encoding",
        "user-agent", "upgrade", "te", "trailer", "keep-alive", "proxy-connection",
    ]

    /// An RFC 7230 token that is not reserved.
    public static func isValidHeaderName(_ name: String) -> Bool {
        let allowed = Set("!#$%&'*+-.^_`|~0123456789abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ")
        guard !name.isEmpty, name.allSatisfy({ allowed.contains($0) }) else { return false }
        return !reservedHeaders.contains(name.lowercased())
    }
}

/// The headers to add to every request for a server. Built per request from the Keychain, so
/// a changed secret applies at once and never sits in a long-lived property.
public struct ProxyCredentials: Sendable, Equatable {
    public var name: String
    public var value: String

    public init(name: String, value: String) {
        self.name = name
        self.value = value
    }

    public static func make(_ auth: ProxyAuth, secret: String?) -> ProxyCredentials? {
        guard let secret, !secret.isEmpty else { return nil }
        switch auth {
        case .none:
            return nil
        case .basic(let username):
            let token = Data("\(username):\(secret)".utf8).base64EncodedString()
            return ProxyCredentials(name: "Authorization", value: "Basic \(token)")
        case .header(let name):
            guard ProxyAuth.isValidHeaderName(name) else { return nil }
            return ProxyCredentials(name: name, value: secret)
        }
    }
}

/// Supplies the proxy credentials for each request. Nil for no proxy auth.
public typealias CredentialsProvider = @Sendable () -> ProxyCredentials?
