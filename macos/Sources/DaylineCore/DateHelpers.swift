import Foundation

public enum DateHelpers {
    private static let dueTimeWindowOrder: [String: (label: String, compact: String, minutes: Int)] = [
        "morning": ("Morning", "AM", 540),
        "afternoon": ("Afternoon", "PM", 840),
        "eod": ("EOD", "EOD", 1020),
        "evening": ("Evening", "Eve", 1140),
    ]

    public static func nowEpochMs() -> Double {
        floor(Date().timeIntervalSince1970 * 1000.0)
    }

    public static func gregorianCalendar() -> Calendar {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone.current
        cal.firstWeekday = 2 // Monday
        return cal
    }

    public static func localDate(_ date: Date = Date(), timeZone: TimeZone = .current) -> String {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = timeZone
        let comps = cal.dateComponents([.year, .month, .day], from: date)
        guard let y = comps.year, let m = comps.month, let d = comps.day else { return "" }
        return String(format: "%04d-%02d-%02d", y, m, d)
    }

    public static func dateComponents(from iso: String) -> (year: Int, month: Int, day: Int)? {
        let parts = iso.split(separator: "-")
        guard parts.count == 3,
              parts[0].count == 4, parts[1].count == 2, parts[2].count == 2,
              let y = Int(parts[0]), let m = Int(parts[1]), let d = Int(parts[2]),
              (1...12).contains(m), (1...31).contains(d)
        else { return nil }
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(secondsFromGMT: 0)!
        var comps = DateComponents()
        comps.year = y
        comps.month = m
        comps.day = d
        comps.hour = 12
        guard let dt = cal.date(from: comps) else { return nil }
        let check = cal.dateComponents([.year, .month, .day], from: dt)
        guard check.year == y && check.month == m && check.day == d else { return nil }
        return (y, m, d)
    }

    public static func validDate(_ raw: String) -> String {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard dateComponents(from: trimmed) != nil else { return "" }
        return trimmed
    }

    public static func dateFromISO(_ iso: String) -> Date? {
        guard let (y, m, d) = dateComponents(from: iso) else { return nil }
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(secondsFromGMT: 0)!
        return cal.date(from: DateComponents(year: y, month: m, day: d, hour: 12))
    }

    public static func daysFrom(_ iso: String, offset: Int) -> String {
        guard let base = dateFromISO(iso) else { return "" }
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(secondsFromGMT: 0)!
        guard let shifted = cal.date(byAdding: .day, value: offset, to: base) else { return "" }
        let c = cal.dateComponents([.year, .month, .day], from: shifted)
        return String(format: "%04d-%02d-%02d", c.year ?? 0, c.month ?? 0, c.day ?? 0)
    }

    public static func monthsFrom(_ iso: String, offset: Int) -> String {
        guard let (y, m, d) = dateComponents(from: iso) else { return "" }
        let totalMonths = (y * 12 + (m - 1)) + offset
        let ty = totalMonths >= 0 ? totalMonths / 12 : (totalMonths - 11) / 12
        let tm = totalMonths - ty * 12 + 1
        let last = lastDayOfMonth(year: ty, month: tm)
        return String(format: "%04d-%02d-%02d", ty, tm, min(d, last))
    }

    public static func lastDayOfMonth(year: Int, month: Int) -> Int {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(secondsFromGMT: 0)!
        let total = year * 12 + (month - 1)
        let ty = total >= 0 ? total / 12 : (total - 11) / 12
        let tm = total - ty * 12 + 1
        guard let dt = cal.date(from: DateComponents(year: ty, month: tm, day: 1, hour: 12)),
              let range = cal.range(of: .day, in: .month, for: dt)
        else { return 28 }
        return range.count
    }

    public static func endOfMonth(year: Int, month: Int) -> String {
        let total = year * 12 + (month - 1)
        let ty = total >= 0 ? total / 12 : (total - 11) / 12
        let tm = total - ty * 12 + 1
        let last = lastDayOfMonth(year: ty, month: tm)
        return String(format: "%04d-%02d-%02d", ty, tm, last)
    }

    /// Monday = 0 ... Sunday = 6
    public static func mondayIndex(for iso: String) -> Int? {
        guard let dt = dateFromISO(iso) else { return nil }
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(secondsFromGMT: 0)!
        let weekday = cal.component(.weekday, from: dt) // Sun=1, Mon=2 ... Sat=7
        return (weekday + 5) % 7
    }

    public static func endOfWeek(_ today: String, offsetWeeks: Int = 0, workWeek: Bool = false) -> String {
        guard let dow = mondayIndex(for: today) else { return "" }
        if offsetWeeks > 0 {
            return daysFrom(today, offset: (4 - dow) + offsetWeeks * 7)
        }
        if dow <= 4 {
            return daysFrom(today, offset: 4 - dow)
        }
        return daysFrom(today, offset: workWeek ? (4 - dow) + 7 : (6 - dow))
    }

    public static func dateDistance(from: String, to: String) -> Int {
        guard let d1 = dateFromISO(from), let d2 = dateFromISO(to) else { return Int.max }
        return Int(round(d2.timeIntervalSince(d1) / 86_400.0))
    }

    public static func isClockTime(_ value: String) -> Bool {
        let parts = value.split(separator: ":")
        guard parts.count == 2, parts[0].count == 2, parts[1].count == 2,
              let h = Int(parts[0]), let m = Int(parts[1])
        else { return false }
        return (0...23).contains(h) && (0...59).contains(m)
    }

    public static func validDueTime(_ raw: String) -> String {
        let clean = raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if clean.isEmpty { return "" }
        if dueTimeWindowOrder[clean] != nil { return clean }
        return isClockTime(clean) ? clean : ""
    }

    public static func dueTimeSortMinutes(_ value: String) -> Int {
        let valid = validDueTime(value)
        if valid.isEmpty { return 1440 }
        if let entry = dueTimeWindowOrder[valid] { return entry.minutes }
        let parts = valid.split(separator: ":")
        guard parts.count == 2, let h = Int(parts[0]), let m = Int(parts[1]) else { return 1440 }
        return h * 60 + m
    }

    public static func dueTimeText(_ value: String, compact: Bool = false) -> String {
        let valid = validDueTime(value)
        if valid.isEmpty { return "" }
        if let entry = dueTimeWindowOrder[valid] {
            return compact ? entry.compact : entry.label
        }
        let parts = valid.split(separator: ":")
        guard parts.count == 2, let h = Int(parts[0]), let m = Int(parts[1]) else { return "" }
        let isPm = h >= 12
        let hour12 = h % 12 == 0 ? 12 : h % 12
        if compact {
            let suffix = isPm ? "p" : "a"
            return m == 0 ? "\(hour12)\(suffix)" : String(format: "%d:%02d%@", hour12, m, suffix)
        }
        return String(format: "%d:%02d %@", hour12, m, isPm ? "PM" : "AM")
    }

    public static func dateText(_ date: String, today: String) -> String {
        guard !date.isEmpty else { return "" }
        if date == today { return "Today" }
        if date == daysFrom(today, offset: 1) { return "Tomorrow" }
        if date == daysFrom(today, offset: -1) { return "Yesterday" }
        guard let dt = dateFromISO(date) else { return date }
        let df = DateFormatter()
        df.timeZone = TimeZone(secondsFromGMT: 0)
        df.locale = Locale.current
        df.dateFormat = date.prefix(4) == today.prefix(4) ? "MMM d" : "MMM d, yyyy"
        return df.string(from: dt)
    }

    public static func formatDuration(_ totalMinutes: Int) -> String {
        guard totalMinutes > 0 else { return "" }
        if totalMinutes < 60 { return "\(totalMinutes)m" }
        let h = totalMinutes / 60
        let m = totalMinutes % 60
        return m == 0 ? "\(h)h" : "\(h)h \(m)m"
    }

    public static func formatCountdown(_ seconds: Int) -> String {
        let clamped = max(0, seconds)
        let m = clamped / 60
        let s = clamped % 60
        return String(format: "%02d:%02d", m, s)
    }

    public static func shiftMonth(_ ym: String, delta: Int) -> String {
        let parts = ym.split(separator: "-")
        guard parts.count == 2, let y = Int(parts[0]), let m = Int(parts[1]) else { return ym }
        let total = y * 12 + (m - 1) + delta
        let ty = total >= 0 ? total / 12 : (total - 11) / 12
        let tm = total - ty * 12 + 1
        return String(format: "%04d-%02d", ty, tm)
    }

    public static func monthTitle(_ ym: String) -> String {
        guard let dt = dateFromISO("\(ym)-01") else { return ym }
        let df = DateFormatter()
        df.timeZone = TimeZone(secondsFromGMT: 0)
        df.dateFormat = "MMMM yyyy"
        return df.string(from: dt)
    }

    public static func dayHeading(_ iso: String) -> String {
        guard let dt = dateFromISO(iso) else { return iso }
        let df = DateFormatter()
        df.timeZone = TimeZone(secondsFromGMT: 0)
        df.dateFormat = "EEEE, MMM d"
        return df.string(from: dt)
    }

    public static func shortHeaderDate(_ iso: String) -> String {
        guard let dt = dateFromISO(iso) else { return iso }
        let df = DateFormatter()
        df.timeZone = TimeZone(secondsFromGMT: 0)
        df.dateFormat = "EEE, MMM d"
        return df.string(from: dt).uppercased()
    }
}
