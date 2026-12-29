// Spoolman for iOS. Copyright (c) 2026 Shikkie. Personal use and modification allowed;
// no redistribution of modified versions; revenue-generating use needs a license. See LICENSE.

/// Namespace for SpoolmanKit-wide constants.
public enum SpoolmanKit {
    /// Kit version, sent as the User-Agent. The app's Settings row uses the bundle version.
    public static let version = "0.1.0"
    /// Spoolman's default port (`SPOOLMAN_PORT`).
    public static let defaultPort = 7912
    /// The REST API lives under this path, after any `SPOOLMAN_BASE_PATH`.
    public static let apiPath = "/api/v1"
    /// The Spoolman release the Kit's fixtures and contract tests were taken from.
    public static let testedServerVersion = "0.27.1"
}
