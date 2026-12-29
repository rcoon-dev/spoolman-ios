// Spoolman for iOS. Copyright (c) 2026 Shikkie. Personal use and modification allowed;
// no redistribution of modified versions; revenue-generating use needs a license. See LICENSE.

import Foundation

/// What happened to a resource, as Spoolman names it in websocket events.
public enum SpoolmanEventType: String, Codable, Hashable, Sendable {
    case added
    case updated
    case deleted
}

/// A setting as it travels in a `setting` event (`SettingKV` in Spoolman's API).
public struct SettingChange: Codable, Hashable, Sendable {
    public var key: String
    public var setting: SettingResponse

    public init(key: String, setting: SettingResponse) {
        self.key = key
        self.setting = setting
    }
}

/// One message from a Spoolman websocket.
///
/// Spoolman sends `{"type": added|updated|deleted, "resource", "date", "payload"}`, where the
/// payload has the same shape as the matching REST response (null fields left out). The root
/// websocket (`<base>/api/v1/`) carries spool, filament, vendor, and setting events. A client
/// that sends any text gets `{"status": "healthy"}` back.
public enum SpoolmanEvent: Hashable, Sendable {
    case spool(SpoolmanEventType, Spool)
    case filament(SpoolmanEventType, Filament)
    case vendor(SpoolmanEventType, Vendor)
    case setting(SpoolmanEventType, SettingChange)
    /// The reply to a text message the client sent.
    case healthy
    /// A resource or type this version does not know. Ignored.
    case unknown(resource: String, type: String)

    public var type: SpoolmanEventType? {
        switch self {
        case .spool(let type, _), .filament(let type, _), .vendor(let type, _), .setting(let type, _):
            return type
        case .healthy, .unknown:
            return nil
        }
    }

    private struct Header: Decodable {
        var type: String?
        var resource: String?
        var status: String?
    }

    private struct Payload<T: Decodable>: Decodable {
        var payload: T
    }

    /// Decodes one text frame. Throws `SpoolmanError.decoding` when the frame is not an event.
    public static func decode(_ text: String) throws -> SpoolmanEvent {
        try decode(Data(text.utf8))
    }

    public static func decode(_ data: Data) throws -> SpoolmanEvent {
        let decoder = JSONDecoder()
        guard let header = try? decoder.decode(Header.self, from: data) else {
            throw SpoolmanError.decoding("SpoolmanEvent")
        }
        if header.status == "healthy", header.resource == nil { return .healthy }
        guard let resource = header.resource, let rawType = header.type else {
            throw SpoolmanError.decoding("SpoolmanEvent")
        }
        guard let type = SpoolmanEventType(rawValue: rawType) else {
            return .unknown(resource: resource, type: rawType)
        }
        do {
            switch resource {
            case "spool":
                return .spool(type, try decoder.decode(Payload<Spool>.self, from: data).payload)
            case "filament":
                return .filament(type, try decoder.decode(Payload<Filament>.self, from: data).payload)
            case "vendor":
                return .vendor(type, try decoder.decode(Payload<Vendor>.self, from: data).payload)
            case "setting":
                return .setting(type, try decoder.decode(Payload<SettingChange>.self, from: data).payload)
            default:
                return .unknown(resource: resource, type: rawType)
            }
        } catch {
            throw SpoolmanError.decoding("\(resource) event payload")
        }
    }
}

/// What the app should do with an event.
public enum LiveChange: Hashable, Sendable {
    /// A spool was added or updated: put this copy in the list.
    case upsertSpool(Spool)
    /// A spool was deleted: take it out of the list.
    case removeSpool(Int)
    /// A filament or vendor changed. Spoolman does not re-send the spools that embed it, so
    /// reload the spool list (and the catalog) to pick up the new copies.
    case reloadSpools
    /// The currency setting changed.
    case currency(String)
    case none

    public init(event: SpoolmanEvent) {
        switch event {
        case .spool(.deleted, let spool):
            self = .removeSpool(spool.id)
        case .spool(_, let spool):
            self = .upsertSpool(spool)
        case .filament, .vendor:
            self = .reloadSpools
        case .setting(_, let change) where change.key == "currency":
            if let code = Self.currencyCode(change.setting) {
                self = .currency(code)
            } else {
                self = .none
            }
        case .setting, .healthy, .unknown:
            self = .none
        }
    }

    /// The currency code. Spoolman stores it as a JSON-encoded string, for example a quoted EUR.
    private static func currencyCode(_ setting: SettingResponse) -> String? {
        if case .string(let code)? = setting.json, !code.isEmpty { return code }
        let value = setting.value.trimmingCharacters(in: .whitespacesAndNewlines)
        return value.isEmpty ? nil : value
    }
}
