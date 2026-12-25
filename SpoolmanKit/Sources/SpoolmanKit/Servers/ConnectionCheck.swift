// Spoolman for iOS. Copyright (c) 2026 Shikkie. Personal use and modification allowed;
// no redistribution of modified versions; revenue-generating use needs a license. See LICENSE.

import Foundation

/// What the add-server form learned by calling the server before saving.
public struct ConnectionReport: Equatable, Sendable {
    public enum Outcome: Equatable, Sendable {
        /// `/info`, `/health`, and a spool read all worked.
        case ok
        /// Something in front of Spoolman wants credentials (or the ones given are wrong).
        case needsCredentials
        /// The address answered, but not as Spoolman's API (wrong port or base path).
        case notSpoolman
        /// Spoolman answered `/info` but says it is not healthy.
        case unhealthy
        case failed(SpoolmanError)
    }

    public var outcome: Outcome
    public var info: ServerInfo?
    public var spoolCount: Int?

    public init(outcome: Outcome, info: ServerInfo? = nil, spoolCount: Int? = nil) {
        self.outcome = outcome
        self.info = info
        self.spoolCount = spoolCount
    }

    public var isOK: Bool { outcome == .ok }

    /// Plain text for the form's footer.
    public var message: String {
        switch outcome {
        case .ok:
            var parts = ["Connected to Spoolman \(info?.version ?? "")".trimmingCharacters(in: .whitespaces)]
            if let count = spoolCount { parts.append(count == 1 ? "1 spool" : "\(count) spools") }
            if let info { parts.append(info.databaseName) }
            var text = parts.joined(separator: ", ") + "."
            if let info, info.updateAvailable, let latest = info.latestVersion {
                text += " Spoolman \(latest) is available."
            }
            if let info, !ServerFeatures(version: info.version).isSupported {
                text += " This Spoolman is older than \(ServerFeatures.minimumVersion); some screens may not work."
            }
            return text
        case .needsCredentials:
            return SpoolmanError.needsCredentials.userMessage
        case .notSpoolman:
            return SpoolmanError.notSpoolman.userMessage
        case .unhealthy:
            return "Spoolman answers but reports it isn't healthy. Check its database. You can still save it."
        case .failed(let error):
            return error.userMessage
        }
    }
}

public enum ConnectionCheck {
    /// Calls `/info` (is this Spoolman, which version), `/health`, then `/spool?limit=1` for
    /// the spool count.
    public static func run(_ client: SpoolmanClient) async -> ConnectionReport {
        let info: ServerInfo
        do {
            info = try await client.info()
        } catch let error as SpoolmanError {
            return report(for: error)
        } catch {
            return ConnectionReport(outcome: .failed(SpoolmanError.from(transport: error)))
        }
        do {
            let health = try await client.health()
            guard health.isHealthy else { return ConnectionReport(outcome: .unhealthy, info: info) }
            var query = SpoolQuery(allowArchived: true)
            query.limit = 1
            let page = try await client.spools(query)
            return ConnectionReport(outcome: .ok, info: info, spoolCount: page.totalCount)
        } catch let error as SpoolmanError {
            var result = report(for: error)
            result.info = info
            return result
        } catch {
            return ConnectionReport(outcome: .failed(SpoolmanError.from(transport: error)), info: info)
        }
    }

    static func report(for error: SpoolmanError) -> ConnectionReport {
        switch error {
        case .needsCredentials: return ConnectionReport(outcome: .needsCredentials)
        case .notSpoolman, .decoding: return ConnectionReport(outcome: .notSpoolman)
        case .notFound: return ConnectionReport(outcome: .notSpoolman)
        default: return ConnectionReport(outcome: .failed(error))
        }
    }
}

/// The add or edit server form's fields and rules.
public struct ServerDraft: Equatable, Sendable {
    public enum AuthKind: String, CaseIterable, Identifiable, Sendable {
        case none, basic, header
        public var id: String { rawValue }
        public var label: String {
            switch self {
            case .none: return "None"
            case .basic: return "User name and password"
            case .header: return "Custom header"
            }
        }
    }

    public var name: String
    public var address: String
    public var authKind: AuthKind
    public var username: String
    public var headerName: String
    /// Password or header value. Blank keeps the stored one when editing.
    public var secret: String
    /// Editing only: remove the stored secret.
    public var removeSecret: Bool

    public init(name: String = "", address: String = "", authKind: AuthKind = .none,
                username: String = "", headerName: String = "Authorization", secret: String = "",
                removeSecret: Bool = false) {
        self.name = name
        self.address = address
        self.authKind = authKind
        self.username = username
        self.headerName = headerName
        self.secret = secret
        self.removeSecret = removeSecret
    }

    public init(editing server: SavedServer) {
        self.init(name: server.name, address: server.address.baseURL.absoluteString)
        switch server.auth {
        case .none: authKind = .none
        case .basic(let user): authKind = .basic; username = user
        case .header(let name): authKind = .header; headerName = name
        }
    }

    public var parsedAddress: ServerAddress? { try? ServerAddress(address) }

    public var transport: TransportSecurity? { parsedAddress.map(TransportSecurity.init) }

    /// The name to save: the typed one, or one made from the address.
    public var resolvedName: String {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmed.isEmpty { return trimmed }
        return parsedAddress.map(SavedServer.suggestedName(for:)) ?? ""
    }

    public var auth: ProxyAuth {
        switch authKind {
        case .none: return .none
        case .basic: return .basic(username: username.trimmingCharacters(in: .whitespacesAndNewlines))
        case .header: return .header(name: headerName.trimmingCharacters(in: .whitespacesAndNewlines))
        }
    }

    /// A problem to show under the address field, or nil.
    public var addressProblem: String? {
        let raw = address.trimmingCharacters(in: .whitespacesAndNewlines)
        if raw.isEmpty { return nil }
        do {
            let parsed = try ServerAddress(raw)
            if TransportSecurity(parsed) == .blocked {
                return "Plain HTTP works only for local addresses (an IP, host, host.local, Tailscale). Use https:// for \(parsed.host)."
            }
            return nil
        } catch ServerAddress.Problem.hasCredentials {
            return "Don't put a user name or password in the address. Use Proxy sign-in below."
        } catch ServerAddress.Problem.notHTTP {
            return "Use http:// or https://."
        } catch {
            return "That isn't a server address."
        }
    }

    /// A problem with the proxy sign-in fields, or nil.
    public var authProblem: String? {
        switch authKind {
        case .none:
            return nil
        case .basic:
            let user = username.trimmingCharacters(in: .whitespacesAndNewlines)
            if user.isEmpty { return "Enter the user name." }
            if user.contains(":") { return "A Basic auth user name can't contain a colon." }
            return nil
        case .header:
            let name = headerName.trimmingCharacters(in: .whitespacesAndNewlines)
            if name.isEmpty { return "Enter the header name, such as Authorization or X-Api-Key." }
            if !ProxyAuth.isValidHeaderName(name) { return "\(name) can't be used as a header name here." }
            return nil
        }
    }

    public var canCheck: Bool { parsedAddress != nil && addressProblem == nil && authProblem == nil }

    /// The secret to store when saving. `.some(nil)` removes the stored one; nil keeps it.
    public func secretChange(isEditing: Bool) -> String?? {
        if authKind == .none { return .some(nil) }
        let cleaned = secret.trimmingCharacters(in: .newlines)
        if !cleaned.isEmpty { return .some(cleaned) }
        if !isEditing || removeSecret { return .some(nil) }
        return nil
    }
}
