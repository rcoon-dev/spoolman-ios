// Spoolman for iOS. Copyright (c) 2026 Shikkie. Personal use and modification allowed;
// no redistribution of modified versions; revenue-generating use needs a license. See LICENSE.

import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// Every failure the Kit reports. `userMessage` is short, plain, and safe to show. Nothing in
/// here ever contains a proxy password or header value.
public enum SpoolmanError: Error, Equatable, Sendable {
    /// Something in front of Spoolman wants credentials: a 401, a proxy's 403 page, a redirect, or
    /// an HTML sign-in page. Spoolman itself never asks.
    case needsCredentials
    /// Spoolman refused (its own 403), e.g. deleting a filament that spools still use.
    case refused(String)
    case notFound(String)
    /// 400 or 422 with Spoolman's reason.
    case validation(String)
    case server(Int, String)
    /// No route to the server: offline, DNS, refused, timed out.
    case unreachable(String)
    /// Plain HTTP to a host outside the local network (ATS).
    case insecureHTTP
    case untrustedCertificate
    /// The reply was not the JSON expected.
    case decoding(String)
    /// Something answered, but not Spoolman's API (wrong port or base path).
    case notSpoolman
    case invalidAddress
    case cancelled

    public var userMessage: String {
        switch self {
        case .needsCredentials:
            return "The server asked for credentials. Spoolman has no login of its own, so this is your reverse proxy: set its user name and password or header in the server settings."
        case .refused(let detail):
            return detail.isEmpty ? "Spoolman refused that." : Self.sentence(detail)
        case .notFound(let detail):
            return detail.isEmpty ? "Not found on the server." : Self.sentence(detail)
        case .validation(let detail):
            return detail.isEmpty
                ? "Spoolman rejected the request." : "Spoolman rejected the request: \(Self.trimmedPeriod(detail))."
        case .server(let status, let detail):
            return detail.isEmpty
                ? "Spoolman had an error (\(status))." : "Spoolman had an error: \(Self.trimmedPeriod(detail))."
        case .unreachable(let reason):
            return "Can't reach Spoolman. \(reason)"
        case .insecureHTTP:
            return "Plain HTTP only works on the local network. Use an HTTPS address for this host."
        case .untrustedCertificate:
            return "The server's certificate isn't trusted."
        case .decoding:
            return "Spoolman sent a reply this app doesn't understand. Update the app or the server."
        case .notSpoolman:
            return "That address answered, but it isn't Spoolman's API. Check the port (7912 by default) and any base path."
        case .invalidAddress:
            return "That isn't a server address. Use host, host:port, or http(s)://host:port/path."
        case .cancelled:
            return "Cancelled."
        }
    }

    private static func sentence(_ text: String) -> String {
        guard let first = text.first else { return text }
        let body = first.uppercased() + text.dropFirst()
        return body.hasSuffix(".") ? body : body + "."
    }

    private static func trimmedPeriod(_ text: String) -> String {
        text.hasSuffix(".") ? String(text.dropLast()) : text
    }

    /// Maps an HTTP status and body. `isHTML` is true when the reply was a web page, which for an
    /// API call means a proxy (or the wrong app) answered.
    static func from(status: Int, body: Data, isHTML: Bool) -> SpoolmanError {
        let decoded = isHTML ? nil : try? JSONDecoder().decode(APIErrorBody.self, from: body)
        let detail = decoded?.summary ?? ""
        switch status {
        case 300..<400:
            return .needsCredentials
        case 401, 407:
            return .needsCredentials
        case 403:
            // Spoolman's own 403s carry {"message"}; a proxy's are HTML or bare.
            return decoded?.message != nil ? .refused(detail) : .needsCredentials
        case 404:
            return decoded == nil ? .notSpoolman : .notFound(detail)
        case 400, 422:
            return .validation(detail)
        default:
            return .server(status, detail)
        }
    }

    /// Maps transport errors.
    public static func from(transport error: Error) -> SpoolmanError {
        if let error = error as? SpoolmanError { return error }
        if error is CancellationError { return .cancelled }
        guard let urlError = error as? URLError else {
            return .unreachable("Check the address and your network.")
        }
        switch urlError.code {
        case .cancelled: return .cancelled
        case .notConnectedToInternet, .networkConnectionLost, .dataNotAllowed:
            return .unreachable("You're offline.")
        case .timedOut: return .unreachable("It didn't answer in time.")
        case .cannotFindHost, .dnsLookupFailed: return .unreachable("The host name wasn't found.")
        case .cannotConnectToHost: return .unreachable("Nothing is listening at that address.")
        case .userAuthenticationRequired: return .needsCredentials
        case .serverCertificateUntrusted, .serverCertificateHasBadDate,
             .serverCertificateNotYetValid, .serverCertificateHasUnknownRoot,
             .clientCertificateRejected, .secureConnectionFailed:
            return .untrustedCertificate
        case .appTransportSecurityRequiresSecureConnection:
            return .insecureHTTP
        default: return .unreachable("Check the address and your network.")
        }
    }
}
