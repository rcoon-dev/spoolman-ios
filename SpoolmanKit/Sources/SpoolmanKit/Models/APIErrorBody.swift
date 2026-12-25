// Spoolman for iOS. Copyright (c) 2026 Shikkie. Personal use and modification allowed;
// no redistribution of modified versions; revenue-generating use needs a license. See LICENSE.

import Foundation

/// Error bodies Spoolman sends: `{"message": "..."}` from its own handlers (400, 403, 404), and
/// FastAPI's `{"detail": [...]}` (422) or `{"detail": "..."}`.
public struct APIErrorBody: Decodable, Hashable, Sendable {
    public struct Issue: Decodable, Hashable, Sendable {
        public var loc: [JSONValue]
        public var msg: String
        public var type: String?

        /// `filament_id` from `["body", "filament_id"]`.
        public var field: String? {
            loc.filter { if case .string(let s) = $0 { return s != "body" && s != "query" && s != "path" }; return false }
                .map(\.description).last
        }
    }

    public var message: String?
    public var issues: [Issue]

    enum CodingKeys: String, CodingKey { case message, detail }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        message = try c.decodeIfPresent(String.self, forKey: .message)
        if let list = try? c.decodeIfPresent([Issue].self, forKey: .detail) {
            issues = list
        } else {
            issues = []
            if message == nil, let text = try? c.decodeIfPresent(String.self, forKey: .detail) {
                message = text
            }
        }
    }

    /// One line for the user: the message, or "filament_id: Field required".
    public var summary: String? {
        if let message, !message.isEmpty { return message }
        guard !issues.isEmpty else { return nil }
        return issues.map { issue in
            issue.field.map { "\($0): \(issue.msg)" } ?? issue.msg
        }.joined(separator: "; ")
    }
}
