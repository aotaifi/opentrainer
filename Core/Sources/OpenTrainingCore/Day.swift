import Foundation

/// A calendar day without time or time zone. Stored as `yyyy-MM-dd`.
public struct Day: Hashable, Comparable, Sendable, Codable, Identifiable {
    /// Days since 1970-01-01 in the proleptic Gregorian calendar.
    public let number: Int

    public init(number: Int) { self.number = number }

    public init(_ date: Date, calendar: Calendar = .current) {
        var gregorian = Calendar(identifier: .gregorian)
        gregorian.timeZone = calendar.timeZone
        let c = gregorian.dateComponents([.year, .month, .day], from: date)
        self = Day(year: c.year!, month: c.month!, day: c.day!)!
    }

    public init?(year: Int, month: Int, day: Int) {
        let c = DateComponents(year: year, month: month, day: day)
        guard let date = Self.utc.date(from: c) else { return nil }
        let back = Self.utc.dateComponents([.year, .month, .day], from: date)
        guard back.year == year, back.month == month, back.day == day else { return nil }
        number = Int((date.timeIntervalSince1970 / 86_400).rounded(.down))
    }

    /// Reads `2026-12-30`, `30.12.2026` and `30.12.26`.
    public init?(_ text: String) {
        let t = text.trimmingCharacters(in: .whitespaces)
        let iso = t.prefix(10).split(separator: "-").map { Int($0) }
        if iso.count == 3, let y = iso[0], let m = iso[1], let d = iso[2], y > 1900,
           t.count == 10 || t.dropFirst(10).first == "T" || t.dropFirst(10).first == " " {
            self.init(year: y, month: m, day: d)
            return
        }
        let de = t.split(separator: ".").map { Int($0) }
        if de.count == 3, let d = de[0], let m = de[1], var y = de[2] {
            if y < 100 { y += 2000 }
            self.init(year: y, month: m, day: d)
            return
        }
        return nil
    }

    /// Google Sheets counts days from 1899-12-30.
    public init(sheetsSerial: Double) { number = Int(sheetsSerial.rounded(.down)) - 25_569 }

    public var iso: String {
        let c = Self.utc.dateComponents([.year, .month, .day], from: utcDate)
        return String(format: "%04d-%02d-%02d", c.year!, c.month!, c.day!)
    }

    private var utcDate: Date { Date(timeIntervalSince1970: Double(number) * 86_400) }

    /// Local noon, safe for formatting and pickers in every time zone.
    public var date: Date {
        var gregorian = Calendar(identifier: .gregorian)
        gregorian.timeZone = Calendar.current.timeZone
        var c = Self.utc.dateComponents([.year, .month, .day], from: utcDate)
        c.hour = 12
        return gregorian.date(from: c)!
    }

    public var id: Int { number }
    public static var today: Day { Day(Date()) }
    /// 0 = Monday … 6 = Sunday.
    public var weekday: Int { ((number + 3) % 7 + 7) % 7 }
    public var monday: Day { self - weekday }
    public var dayOfMonth: Int { Self.utc.component(.day, from: utcDate) }

    public static func < (a: Day, b: Day) -> Bool { a.number < b.number }
    public static func + (a: Day, n: Int) -> Day { Day(number: a.number + n) }
    public static func - (a: Day, n: Int) -> Day { Day(number: a.number - n) }

    private static let utc: Calendar = {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "UTC")!
        return c
    }()

    public init(from decoder: Decoder) throws {
        let s = try decoder.singleValueContainer().decode(String.self)
        guard let day = Day(s) else {
            throw DecodingError.dataCorrupted(.init(codingPath: decoder.codingPath, debugDescription: "Bad day \(s)"))
        }
        self = day
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.singleValueContainer()
        try c.encode(iso)
    }
}
