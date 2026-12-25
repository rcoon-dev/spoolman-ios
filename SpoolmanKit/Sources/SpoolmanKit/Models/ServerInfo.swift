// Spoolman for iOS. Copyright (c) 2026 Shikkie. Personal use and modification allowed;
// no redistribution of modified versions; revenue-generating use needs a license. See LICENSE.

import Foundation

/// `GET /api/v1/info`.
public struct ServerInfo: Codable, Hashable, Sendable {
    public var version: String
    public var debugMode: Bool
    public var automaticBackups: Bool
    public var dataDir: String?
    public var logsDir: String?
    public var backupsDir: String?
    /// `sqlite`, `postgres`, `mysql`, or `cockroachdb`.
    public var dbType: String
    public var externalDBName: String?
    public var gitCommit: String?
    public var buildDate: String?
    public var latestVersion: String?
    public var updateAvailable: Bool

    public init(version: String, debugMode: Bool = false, automaticBackups: Bool = true,
                dataDir: String? = nil, logsDir: String? = nil, backupsDir: String? = nil,
                dbType: String = "sqlite", externalDBName: String? = nil, gitCommit: String? = nil,
                buildDate: String? = nil, latestVersion: String? = nil, updateAvailable: Bool = false) {
        self.version = version
        self.debugMode = debugMode
        self.automaticBackups = automaticBackups
        self.dataDir = dataDir
        self.logsDir = logsDir
        self.backupsDir = backupsDir
        self.dbType = dbType
        self.externalDBName = externalDBName
        self.gitCommit = gitCommit
        self.buildDate = buildDate
        self.latestVersion = latestVersion
        self.updateAvailable = updateAvailable
    }

    enum CodingKeys: String, CodingKey {
        case version
        case debugMode = "debug_mode"
        case automaticBackups = "automatic_backups"
        case dataDir = "data_dir"
        case logsDir = "logs_dir"
        case backupsDir = "backups_dir"
        case dbType = "db_type"
        case externalDBName = "external_db_name"
        case gitCommit = "git_commit"
        case buildDate = "build_date"
        case latestVersion = "latest_version"
        case updateAvailable = "update_available"
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        version = try c.decode(String.self, forKey: .version)
        debugMode = try c.decodeIfPresent(Bool.self, forKey: .debugMode) ?? false
        automaticBackups = try c.decodeIfPresent(Bool.self, forKey: .automaticBackups) ?? false
        dataDir = try c.decodeIfPresent(String.self, forKey: .dataDir)
        logsDir = try c.decodeIfPresent(String.self, forKey: .logsDir)
        backupsDir = try c.decodeIfPresent(String.self, forKey: .backupsDir)
        dbType = try c.decodeIfPresent(String.self, forKey: .dbType) ?? "sqlite"
        externalDBName = try c.decodeIfPresent(String.self, forKey: .externalDBName)
        gitCommit = try c.decodeIfPresent(String.self, forKey: .gitCommit)
        buildDate = try c.decodeIfPresent(String.self, forKey: .buildDate)
        latestVersion = try c.decodeIfPresent(String.self, forKey: .latestVersion)
        updateAvailable = try c.decodeIfPresent(Bool.self, forKey: .updateAvailable) ?? false
    }

    /// "SQLite", "PostgreSQL", ...
    public var databaseName: String {
        switch dbType.lowercased() {
        case "sqlite": return "SQLite"
        case "postgres", "postgresql": return "PostgreSQL"
        case "mysql": return "MySQL"
        case "cockroachdb": return "CockroachDB"
        default: return dbType
        }
    }
}

/// `GET /api/v1/health`.
public struct HealthCheck: Codable, Hashable, Sendable {
    public var status: String
    public var isHealthy: Bool { status == "healthy" }
}

/// `GET /api/v1/setting/{key}`. `value` is JSON-encoded (`"\"EUR\""`).
public struct SettingResponse: Codable, Hashable, Sendable {
    public var value: String
    public var isSet: Bool
    public var type: String

    enum CodingKeys: String, CodingKey {
        case value, type
        case isSet = "is_set"
    }

    /// The decoded value, e.g. `.string("EUR")`.
    public var json: JSONValue? {
        guard let data = value.data(using: .utf8) else { return nil }
        return try? JSONDecoder().decode(JSONValue.self, from: data)
    }

    /// The value as a plain string when it is a JSON string.
    public var stringValue: String? {
        if case .string(let text)? = json { return text }
        return nil
    }
}
