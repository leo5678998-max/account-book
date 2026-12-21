import Foundation

enum Formatters {
    private static let currencyFormatter: NumberFormatter = {
        let f = NumberFormatter()
        f.numberStyle = .decimal
        f.maximumFractionDigits = 0
        f.minimumFractionDigits = 0
        return f
    }()

    private static let decimalFormatter: NumberFormatter = {
        let f = NumberFormatter()
        f.numberStyle = .decimal
        f.maximumFractionDigits = 2
        f.minimumFractionDigits = 0
        return f
    }()

    static func twd(_ amount: Double, showSign: Bool = false) -> String {
        let absVal = abs(amount)
        let formatted = currencyFormatter.string(from: NSNumber(value: absVal)) ?? "\(Int(absVal))"
        if showSign {
            let sign = amount >= 0 ? "+" : "-"
            return "\(sign)NT$ \(formatted)"
        }
        return amount < 0 ? "-NT$ \(formatted)" : "NT$ \(formatted)"
    }

    static func currency(_ amount: Double, code: String = "TWD") -> String {
        if code.uppercased() == "TWD" {
            return twd(amount)
        }
        let formatted = decimalFormatter.string(from: NSNumber(value: amount)) ?? String(format: "%.2f", amount)
        return "\(code.uppercased()) \(formatted)"
    }

    static func compactTWD(_ amount: Double) -> String {
        let absVal = abs(amount)
        let prefix = amount < 0 ? "-" : ""
        if absVal >= 10_000 {
            return String(format: "%@%.1f萬", prefix, absVal / 10_000.0)
        }
        let formatted = currencyFormatter.string(from: NSNumber(value: absVal)) ?? "\(Int(absVal))"
        return "\(prefix)\(formatted)"
    }

    private static let dateParsers: [DateFormatter] = {
        let patterns = [
            "yyyy-MM-dd'T'HH:mm:ss.SSSSSS",
            "yyyy-MM-dd'T'HH:mm:ss.SSS",
            "yyyy-MM-dd'T'HH:mm:ss",
            "yyyy-MM-dd HH:mm:ss",
            "yyyy-MM-dd"
        ]
        return patterns.map { pattern in
            let df = DateFormatter()
            df.locale = Locale(identifier: "en_US_POSIX")
            df.timeZone = TimeZone(identifier: "Asia/Taipei") ?? .current
            df.dateFormat = pattern
            return df
        }
    }()

    private static let isoWithZoneFormatter: ISO8601DateFormatter = {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return f
    }()

    private static let isoBasicZoneFormatter: ISO8601DateFormatter = {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime]
        return f
    }()

    static func parseDate(_ raw: String?) -> Date? {
        guard let raw = raw?.trimmingCharacters(in: .whitespacesAndNewlines), !raw.isEmpty else {
            return nil
        }
        if let d = isoWithZoneFormatter.date(from: raw) { return d }
        if let d = isoBasicZoneFormatter.date(from: raw) { return d }
        for parser in dateParsers {
            if let d = parser.date(from: raw) { return d }
        }
        return nil
    }

    private static let displayDateTimeFormatter: DateFormatter = {
        let df = DateFormatter()
        df.locale = Locale(identifier: "zh_TW")
        df.timeZone = TimeZone(identifier: "Asia/Taipei") ?? .current
        df.dateFormat = "MM/dd HH:mm"
        return df
    }()

    private static let displayDateOnlyFormatter: DateFormatter = {
        let df = DateFormatter()
        df.locale = Locale(identifier: "zh_TW")
        df.timeZone = TimeZone(identifier: "Asia/Taipei") ?? .current
        df.dateFormat = "yyyy/MM/dd"
        return df
    }()

    private static let apiDateTimeFormatter: DateFormatter = {
        let df = DateFormatter()
        df.locale = Locale(identifier: "en_US_POSIX")
        df.timeZone = TimeZone(identifier: "Asia/Taipei") ?? .current
        df.dateFormat = "yyyy-MM-dd'T'HH:mm:ss"
        return df
    }()

    private static let apiDateOnlyFormatter: DateFormatter = {
        let df = DateFormatter()
        df.locale = Locale(identifier: "en_US_POSIX")
        df.timeZone = TimeZone(identifier: "Asia/Taipei") ?? .current
        df.dateFormat = "yyyy-MM-dd"
        return df
    }()

    private static let yearMonthFormatter: DateFormatter = {
        let df = DateFormatter()
        df.locale = Locale(identifier: "en_US_POSIX")
        df.timeZone = TimeZone(identifier: "Asia/Taipei") ?? .current
        df.dateFormat = "yyyy-MM"
        return df
    }()

    static func displayDateTime(_ raw: String?) -> String {
        guard let d = parseDate(raw) else { return raw ?? "" }
        return displayDateTimeFormatter.string(from: d)
    }

    static func displayDate(_ raw: String?) -> String {
        guard let d = parseDate(raw) else { return raw ?? "" }
        return displayDateOnlyFormatter.string(from: d)
    }

    static func toAPIDateTime(_ date: Date) -> String {
        apiDateTimeFormatter.string(from: date)
    }

    static func toAPIDateOnly(_ date: Date) -> String {
        apiDateOnlyFormatter.string(from: date)
    }

    static func yearMonth(from raw: String?) -> String {
        guard let raw = raw, raw.count >= 7 else { return "" }
        return String(raw.prefix(7))
    }

    static func yearMonthString(_ date: Date) -> String {
        yearMonthFormatter.string(from: date)
    }
}
