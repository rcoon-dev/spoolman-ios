// Spoolman for iOS. Copyright (c) 2026 Shikkie. Personal use and modification allowed;
// no redistribution of modified versions; revenue-generating use needs a license. See LICENSE.

import Foundation

/// How safe the link to a server is, and whether iOS will allow it at all.
///
/// The app's ATS settings are `NSAllowsLocalNetworking` plus a plain-HTTP exception for the
/// `ts.net` (Tailscale MagicDNS) domain. Keep `atsAllows` in
/// step with `Spoolman/Info.plist`.
public enum TransportSecurity: Equatable, Sendable {
    /// HTTPS.
    case encrypted
    /// Plain HTTP over Tailscale (`*.ts.net` or a 100.64.0.0/10 address): WireGuard encrypts it.
    case tailscale
    /// Plain HTTP on the local network: anyone on the network can read it, including proxy
    /// credentials.
    case plainHTTP
    /// Plain HTTP to a public host name. iOS blocks it; use HTTPS or an IP address.
    case blocked

    public init(_ address: ServerAddress) {
        if address.isHTTPS {
            self = .encrypted
        } else if Self.isTailscale(address.host) {
            self = .tailscale
        } else if Self.atsAllowsPlainHTTP(address.host) {
            self = .plainHTTP
        } else {
            self = .blocked
        }
    }

    /// One line for the form and the server row, or nil when there is nothing to say.
    public var warning: String? {
        switch self {
        case .encrypted:
            return nil
        case .tailscale:
            return "Plain HTTP over Tailscale. Tailscale encrypts the connection."
        case .plainHTTP:
            return "Not encrypted (HTTP). Anyone on this network can see your spools and any proxy password."
        case .blocked:
            return "iOS only allows plain HTTP to local addresses. Use HTTPS, an IP address, or a .local name."
        }
    }

    public var isAllowed: Bool { self != .blocked }

    /// Hosts ATS `NSAllowsLocalNetworking` lets through over plain HTTP (IP literals, `.local`,
    /// single-label names) plus the app's exception domains.
    public static func atsAllowsPlainHTTP(_ host: String) -> Bool {
        let host = host.lowercased()
        if host.hasSuffix(".local") { return true }
        if host.hasSuffix(".ts.net") { return true }
        if !host.contains(".") { return true }
        if host.contains(":") { return true }  // IPv6 literal
        return ipv4(host) != nil
    }

    public static func isTailscale(_ host: String) -> Bool {
        let host = host.lowercased()
        if host.hasSuffix(".ts.net") { return true }
        guard let octets = ipv4(host) else { return host.hasPrefix("fd7a:115c:a1e0:") }
        return octets[0] == 100 && (64...127).contains(octets[1])
    }

    static func ipv4(_ host: String) -> [Int]? {
        let parts = host.split(separator: ".", omittingEmptySubsequences: false)
        guard parts.count == 4 else { return nil }
        let octets = parts.compactMap { UInt8($0) }.map(Int.init)
        return octets.count == 4 ? octets : nil
    }
}
