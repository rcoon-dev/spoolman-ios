// Spoolman for iOS. Copyright (c) 2026 Shikkie. Personal use and modification allowed;
// no redistribution of modified versions; revenue-generating use needs a license. See LICENSE.

import Foundation

/// A Spoolman server the user added. Never holds a secret: a proxy password or header value
/// lives in the `SecretStore` under `secretAccount`.
public struct SavedServer: Codable, Hashable, Sendable, Identifiable {
    public var id: UUID
    public var name: String
    public var address: ServerAddress
    /// Reverse-proxy auth in front of Spoolman. The user name and header name are not secret.
    public var auth: ProxyAuth
    /// Spoolman's version at the last successful connect (`0.27.1`).
    public var serverVersion: String?
    public var lastConnectedAt: Date?
    public var createdAt: Date

    public init(id: UUID = UUID(), name: String, address: ServerAddress, auth: ProxyAuth = .none,
                serverVersion: String? = nil, lastConnectedAt: Date? = nil, createdAt: Date? = nil) {
        self.id = id
        self.name = name
        self.address = address
        self.auth = auth
        self.serverVersion = serverVersion
        self.lastConnectedAt = lastConnectedAt
        // Whole seconds, so the value survives the ISO 8601 file round trip unchanged.
        self.createdAt = createdAt ?? Date(timeIntervalSince1970: Date().timeIntervalSince1970.rounded(.down))
    }

    enum CodingKeys: String, CodingKey {
        case id, name, address, auth, serverVersion, lastConnectedAt, createdAt
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(UUID.self, forKey: .id)
        name = try c.decode(String.self, forKey: .name)
        address = try c.decode(ServerAddress.self, forKey: .address)
        auth = try c.decodeIfPresent(ProxyAuth.self, forKey: .auth) ?? .none
        serverVersion = try c.decodeIfPresent(String.self, forKey: .serverVersion)
        lastConnectedAt = try c.decodeIfPresent(Date.self, forKey: .lastConnectedAt)
        createdAt = try c.decodeIfPresent(Date.self, forKey: .createdAt) ?? Date(timeIntervalSince1970: 0)
    }

    /// The Keychain account for this server's proxy secret.
    public var secretAccount: String { "proxy-secret.\(id.uuidString)" }

    public var transport: TransportSecurity { TransportSecurity(address) }

    /// A default name from the address: `spoolman` for `http://spoolman.example.ts.net:7912`.
    public static func suggestedName(for address: ServerAddress) -> String {
        let host = address.host
        if TransportSecurity.ipv4(host) != nil || host.contains(":") { return host }
        return host.split(separator: ".").first.map(String.init) ?? host
    }
}
