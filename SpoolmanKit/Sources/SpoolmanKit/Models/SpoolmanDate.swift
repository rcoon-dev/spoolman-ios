// Spoolman for iOS. Copyright (c) 2026 Shikkie. Personal use and modification allowed;
// no redistribution of modified versions; revenue-generating use needs a license. See LICENSE.

import Foundation

/// Parses Spoolman timestamps.
///
/// Spoolman sends UTC ISO 8601, usually `2026-12-09T03:09:06Z`. Older servers and some routes
/// leave the zone off (UTC is assumed) or add fractional seconds or an offset.
/// `ISO8601DateFormatter` rejects six digits on some OS versions, so this parses by hand.
public enum SpoolmanDate {
    public static func parse(_ text: String?) -> Date? {
        guard let text, !text.isEmpty else { return nil }
        let scalars = Array(text.utf8)
        func digits(_ start: Int, _ count: Int) -> Int? {
            guard start + count <= scalars.count else { return nil }
            var value = 0
            for index in start..<(start + count) {
                let byte = scalars[index]
                guard byte >= 48, byte <= 57 else { return nil }
                value = value * 10 + Int(byte - 48)
            }
            return value
        }
        guard scalars.count >= 19,
              let year = digits(0, 4), scalars[4] == 45,
              let month = digits(5, 2), scalars[7] == 45,
              let day = digits(8, 2), scalars[10] == 84 || scalars[10] == 32,
              let hour = digits(11, 2), scalars[13] == 58,
              let minute = digits(14, 2), scalars[16] == 58,
              let second = digits(17, 2)
        else { return nil }
        var index = 19
        var fraction = 0.0
        if index < scalars.count, scalars[index] == 46 {
            index += 1
            var scale = 0.1
            while index < scalars.count, scalars[index] >= 48, scalars[index] <= 57 {
                fraction += Double(scalars[index] - 48) * scale
                scale /= 10
                index += 1
            }
        }
        var offset = 0
        if index < scalars.count {
            let sign = scalars[index]
            if sign == 90 || sign == 122 {
                index += 1
            } else if sign == 43 || sign == 45 {
                guard let hours = digits(index + 1, 2) else { return nil }
                var minutes = 0
                if index + 3 < scalars.count {
                    let next = scalars[index + 3] == 58 ? index + 4 : index + 3
                    guard let parsed = digits(next, 2) else { return nil }
                    minutes = parsed
                    index = next + 2
                } else {
                    index += 3
                }
                offset = (hours * 3600 + minutes * 60) * (sign == 45 ? -1 : 1)
            } else {
                return nil
            }
        }
        guard index == scalars.count else { return nil }
        var components = DateComponents()
        components.calendar = Calendar(identifier: .gregorian)
        components.timeZone = TimeZone(secondsFromGMT: 0)
        components.year = year
        components.month = month
        components.day = day
        components.hour = hour
        components.minute = minute
        components.second = second
        guard let base = components.date else { return nil }
        return base.addingTimeInterval(fraction - Double(offset))
    }
}

extension SpoolmanDate {
    /// `2026-12-09T03:09:06Z`, the form Spoolman accepts for `first_used` and `last_used`.
    public static func format(_ date: Date) -> String {
        let seconds = Int(date.timeIntervalSince1970.rounded(.down))
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        let c = calendar.dateComponents([.year, .month, .day, .hour, .minute, .second],
                                        from: Date(timeIntervalSince1970: TimeInterval(seconds)))
        func pad(_ value: Int?, _ width: Int) -> String {
            let text = String(value ?? 0)
            return String(repeating: "0", count: max(0, width - text.count)) + text
        }
        return "\(pad(c.year, 4))-\(pad(c.month, 2))-\(pad(c.day, 2))T"
            + "\(pad(c.hour, 2)):\(pad(c.minute, 2)):\(pad(c.second, 2))Z"
    }
}

extension KeyedDecodingContainer {
    func spoolmanDate(_ key: Key) throws -> Date? {
        guard let text = try decodeIfPresent(String.self, forKey: key) else { return nil }
        return SpoolmanDate.parse(text)
    }

    func spoolmanDateRequired(_ key: Key) throws -> Date {
        guard let date = try spoolmanDate(key) else {
            throw DecodingError.dataCorruptedError(forKey: key, in: self,
                                                   debugDescription: "Missing or unreadable date")
        }
        return date
    }
}
