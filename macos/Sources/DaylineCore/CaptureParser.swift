import Foundation

public struct ParsedCapture: Equatable, Sendable {
    public var title: String
    public var space: TaskSpace?
    public var due: String?
    public var dueTime: String?
    public var priority: TaskPriority?
    public var minutes: Int?

    public init(
        title: String,
        space: TaskSpace? = nil,
        due: String? = nil,
        dueTime: String? = nil,
        priority: TaskPriority? = nil,
        minutes: Int? = nil
    ) {
        self.title = title
        self.space = space
        self.due = due
        self.dueTime = dueTime
        self.priority = priority
        self.minutes = minutes
    }
}

public enum CaptureParser {
    private static let weekdays = ["mon", "tue", "wed", "thu", "fri", "sat", "sun"]
    private static let months = ["jan", "feb", "mar", "apr", "may", "jun", "jul", "aug", "sep", "oct", "nov", "dec"]
    private static let quantities = ["a", "one", "two", "three", "four", "five", "six", "seven", "eight", "nine", "ten"]

    private static let weekdayPattern = #"(?:next\s+|this\s+)?(?:mon(?:day)?|tue(?:s(?:day)?)?|wed(?:nesday)?|thu(?:rs?(?:day)?)?|fri(?:day)?|sat(?:urday)?|sun(?:day)?)"#
    private static let monthPattern = #"(?:jan(?:uary)?|feb(?:ruary)?|mar(?:ch)?|apr(?:il)?|may|jun(?:e)?|jul(?:y)?|aug(?:ust)?|sep(?:t(?:ember)?)?|oct(?:ober)?|nov(?:ember)?|dec(?:ember)?)\.?"#
    private static let monthDayPattern = #"\d{1,2}(?:st|nd|rd|th)?"#
    private static let monthDatePattern = "(?:\(monthPattern)\\s+\(monthDayPattern)|\(monthDayPattern)\\s+\(monthPattern))(?:,?\\s+\\d{4})?"
    private static let relQtyPattern = "(?:\\d{1,3}|\(quantities.joined(separator: "|")))"
    private static let relUnitPattern = #"(?:days?|weeks?|months?)"#
    private static let relDatePattern = "(?:in|within)\\s+(?:(?:the\\s+)?next\\s+(?:\(relQtyPattern)\\s+)?\(relUnitPattern)|\(relQtyPattern)\\s+\(relUnitPattern))"
    private static let timeOfDayPattern = #"morning|afternoon|evening|night|noon|midnight|eod|cob|end\s+of\s+(?:the\s+)?day"#
    private static let clockTimePattern = #"(?:at\s+)?(?:\d{1,2}(?::\d{2})?\s*(?:a\.?m\.?|p\.?m\.?)|\d{1,2}:\d{2})"#
    private static let standaloneClockPattern = #"(?:at\s+)?\d{1,2}(?::\d{2})?\s*(?:a\.?m\.?|p\.?m\.?)|(?:at|by)\s+(?:[01]?\d|2[0-3]):[0-5]\d"#
    private static let dayLeadPattern = #"(?:(?:end\s+of\s+(?:the\s+)?day|eod|cob|first\s+thing)\s+(?:on\s+)?)"#
    private static let dayQualPattern = "(?:(?:\\s+(?:in\\s+the|at|by))?\\s+(?:\(timeOfDayPattern))|\\s+\(clockTimePattern))"
    private static let coreDayPattern = "day after tomorrow|tomorrow|today|\(weekdayPattern)|\\d{4}-\\d{2}-\\d{2}|\(monthDatePattern)"
    private static let todayPhrasePattern = "tonight|this\\s+(?:morning|afternoon|evening)|(?:the\\s+)?end\\s+of\\s+(?:(?:the|this)\\s+)?day|(?:the\\s+)?end\\s+of\\s+today|eod|cob|\(standaloneClockPattern)"
    private static let periodEndPattern = "(?:the\\s+)?end\\s+of\\s+(?:(?:the\\s+|this\\s+|next\\s+)?(?:(?:work\\s+|business\\s+)?week|month|year)|q[1-4](?:\\s+\\d{4})?|\(monthPattern)(?:,?\\s+\\d{4})?|\\d{4})|(?:sometime\\s+)?(?:this|next)\\s+(?:(?:work\\s+|business\\s+)?week|month|year)|eow|eom|eoy"
    private static let datePhrasePattern = "\(periodEndPattern)|\(dayLeadPattern)?(?:\(coreDayPattern))(?:\(dayQualPattern))?|\(todayPhrasePattern)|\(relDatePattern)"
    private static let deadlineCuePattern = #"by|before|on|for|no later than|(?:(?:it['’]s|it is|this is)\s+)?due(?:\s+(?:by|on|at))?|(?:the\s+)?deadline(?:\s+is)?"#
    private static let priorityPhrasePattern = #"not\s+(?:important|urgent)|no\s+rush|low\s+priority|normal\s+priority|(?:high|top)\s+priority|important|urgent|asap"#

    private static func makeRegex(_ pattern: String) -> NSRegularExpression {
        try! NSRegularExpression(pattern: pattern, options: [.caseInsensitive])
    }

    private static func tailRegex(_ phrase: String) -> NSRegularExpression {
        makeRegex("(?:\\s*[,;.!?—]\\s+|\\s*[,;]\\s*|\\s+)(?:\(phrase))\\s*[.!?]*$")
    }

    private static let standaloneTodayRe = makeRegex("^(?:\(todayPhrasePattern))$")
    private static let stripDayLeadRe = makeRegex("^\(dayLeadPattern)")
    private static let stripDayQualRe = makeRegex("\(dayQualPattern)$")
    private static let shorthandTailRe = tailRegex(#"(#work|#personal|#inbox|!high|!low|!normal|p[123]|\d{1,3}m)"#)
    private static let priorityTailRe = tailRegex("(?:and\\s+)?(?:(?:it['’]s|it is|this (?:task |item )?is|mark (?:it|this) as)\\s+(?:(?:an?|the)\\s+)?(?:(?:very|really)\\s+)?(\(priorityPhrasePattern))(?:\\s+(?:item|task|one))?|priority(?:\\s*:\\s*|\\s+)(high|normal|low)|(\(priorityPhrasePattern)))")
    private static let dateTailRe = tailRegex("(?:(\(deadlineCuePattern))(?:\\s*:\\s*|\\s+))?(\(datePhrasePattern))")
    private static let spaceTailRe = tailRegex(#"(?:(?:it['’]s|it is|this is)\s+)?(?:for|in|under)\s+(?:my\s+)?(work|personal|inbox)(?:\s+(?:space|list))?"#)
    private static let capturePrefixRe = makeRegex("^(?:(work|personal|inbox)\\s*:|(\(priorityPhrasePattern))\\s*:|(?:(by|before|due|on|no later than)\\s+)?(\(datePhrasePattern))\\s*[,;:])\\s*")
    private static let priorityGuardRe = makeRegex(#"\b(?:why|whether|is|are|anything|something)\s*$"#)
    private static let dateGuardRe = makeRegex(#"\b(?:from|since|through|until|after|dated)\s*$"#)
    private static let twoWordsRe = makeRegex(#"\S\s+\S"#)
    private static let ampmRe = makeRegex(#"(?:^|\s)(?:at\s+)?(\d{1,2})(?::(\d{2}))?\s*(a\.?m\.?|p\.?m\.?)$"#)
    private static let h24Re = makeRegex(#"(?:^|\s)(?:at\s+)?(\d{1,2}):(\d{2})$"#)
    private static let barePeriodRe = makeRegex(#"^(?:sometime\s+)?(this|next)\s+(?:(work|business)\s+)?(week|month|year)$"#)
    private static let endOfRe = makeRegex(#"^(?:the\s+)?end\s+of\s+(.+)$"#)
    private static let quarterRe = makeRegex(#"^q([1-4])(?:\s+(\d{4}))?$"#)
    private static let fourDigitsRe = makeRegex(#"^\d{4}$"#)

    private static func group(_ match: NSTextCheckingResult, _ idx: Int, in text: String) -> String? {
        guard idx < match.numberOfRanges else { return nil }
        let range = match.range(at: idx)
        guard range.location != NSNotFound, let r = Range(range, in: text) else { return nil }
        return String(text[r])
    }

    private static func firstMatch(_ re: NSRegularExpression, in text: String) -> NSTextCheckingResult? {
        let nsRange = NSRange(text.startIndex..<text.endIndex, in: text)
        return re.firstMatch(in: text, options: [], range: nsRange)
    }

    private static func matches(_ re: NSRegularExpression, in text: String) -> Bool {
        firstMatch(re, in: text) != nil
    }

    private static func capturePriority(_ phrase: String) -> TaskPriority {
        let label = phrase.lowercased().replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression)
        if label.hasPrefix("low") || label.hasPrefix("not ") || label.hasPrefix("no rush") {
            return .low
        }
        return label.hasPrefix("normal") ? .normal : .high
    }

    private static func capturePeriodEnd(_ normalized: String, today: String) -> String {
        let lower = normalized.lowercased()
        guard let (cy, cm, _) = DateHelpers.dateComponents(from: today) else { return "" }
        if lower == "eow" { return DateHelpers.endOfWeek(today) }
        if lower == "eom" { return DateHelpers.endOfMonth(year: cy, month: cm) }
        if lower == "eoy" { return String(format: "%04d-12-31", cy) }

        if let bare = firstMatch(barePeriodRe, in: lower),
           let which = group(bare, 1, in: lower),
           let unit = group(bare, 3, in: lower) {
            let isNext = which == "next"
            let workMod = group(bare, 2, in: lower) != nil
            if unit == "week" { return DateHelpers.endOfWeek(today, offsetWeeks: isNext ? 1 : 0, workWeek: workMod) }
            if unit == "month" { return DateHelpers.endOfMonth(year: cy, month: cm + (isNext ? 1 : 0)) }
            return String(format: "%04d-12-31", cy + (isNext ? 1 : 0))
        }

        guard let endMatch = firstMatch(endOfRe, in: lower),
              let target = group(endMatch, 1, in: lower)
        else { return "" }

        if target.range(of: #"^(?:(?:the|this)\s+)?(?:(?:work|business)\s+)?week$"#, options: .regularExpression) != nil {
            let isWork = target.range(of: #"\b(?:work|business)\b"#, options: .regularExpression) != nil
            return DateHelpers.endOfWeek(today, offsetWeeks: 0, workWeek: isWork)
        }
        if target.range(of: #"^next\s+(?:(?:work|business)\s+)?week$"#, options: .regularExpression) != nil {
            return DateHelpers.endOfWeek(today, offsetWeeks: 1)
        }
        if target.range(of: #"^(?:(?:the|this)\s+)?month$"#, options: .regularExpression) != nil {
            return DateHelpers.endOfMonth(year: cy, month: cm)
        }
        if target == "next month" {
            return DateHelpers.endOfMonth(year: cy, month: cm + 1)
        }
        if target.range(of: #"^(?:(?:the|this)\s+)?year$"#, options: .regularExpression) != nil {
            return String(format: "%04d-12-31", cy)
        }
        if target == "next year" {
            return String(format: "%04d-12-31", cy + 1)
        }
        if matches(fourDigitsRe, in: target) {
            return "\(target)-12-31"
        }
        if let qMatch = firstMatch(quarterRe, in: target),
           let qStr = group(qMatch, 1, in: target),
           let qNum = Int(qStr) {
            let qMonth = qNum * 3
            if let yStr = group(qMatch, 2, in: target), let yVal = Int(yStr) {
                return DateHelpers.endOfMonth(year: yVal, month: qMonth)
            }
            let cand = DateHelpers.endOfMonth(year: cy, month: qMonth)
            return cand >= today ? cand : DateHelpers.endOfMonth(year: cy + 1, month: qMonth)
        }

        let words = target.split(whereSeparator: \.isWhitespace).map(String.init)
        guard let firstWord = words.first,
              let monthIdx = months.firstIndex(of: String(firstWord.prefix(3)))
        else { return "" }
        let monthNum = monthIdx + 1
        if words.count > 1, matches(fourDigitsRe, in: words[1]), let yVal = Int(words[1]) {
            return DateHelpers.endOfMonth(year: yVal, month: monthNum)
        }
        let cand = DateHelpers.endOfMonth(year: cy, month: monthNum)
        return cand >= today ? cand : DateHelpers.endOfMonth(year: cy + 1, month: monthNum)
    }

    private static func captureDate(_ phrase: String, today: String) -> String {
        let stripped = phrase.trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: "[.,]", with: "", options: .regularExpression)
            .replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression)
        if matches(standaloneTodayRe, in: stripped) { return today }
        let period = capturePeriodEnd(stripped, today: today)
        if !period.isEmpty { return period }

        var cleaned = stripped
        if let m = firstMatch(stripDayLeadRe, in: cleaned), let r = Range(m.range, in: cleaned) {
            cleaned.removeSubrange(r)
        }
        if let m = firstMatch(stripDayQualRe, in: cleaned), let r = Range(m.range, in: cleaned) {
            cleaned.removeSubrange(r)
        }
        cleaned = cleaned.trimmingCharacters(in: .whitespacesAndNewlines)
        let words = cleaned.lowercased().split(whereSeparator: \.isWhitespace).map(String.init)
        guard !words.isEmpty else { return "" }
        let dateStr = words.joined(separator: " ")

        if dateStr == "today" || dateStr == "tonight" { return today }
        if dateStr == "tomorrow" { return DateHelpers.daysFrom(today, offset: 1) }
        if dateStr == "day after tomorrow" { return DateHelpers.daysFrom(today, offset: 2) }

        if (words[0] == "in" || words[0] == "within"), words.count >= 2 {
            let unit = words[words.count - 1]
            let rawCount = words[words.count - 2]
            let count: Int
            if let num = Int(rawCount) {
                count = num
            } else if rawCount == "a" || rawCount == "next" {
                count = 1
            } else if let idx = quantities.firstIndex(of: rawCount) {
                count = idx
            } else {
                return ""
            }
            if unit.hasPrefix("month") { return DateHelpers.monthsFrom(today, offset: count) }
            return DateHelpers.daysFrom(today, offset: count * (unit.hasPrefix("week") ? 7 : 1))
        }

        if dateStr.contains("-") {
            return DateHelpers.validDate(dateStr)
        }

        let lastPrefix = String(words[words.count - 1].prefix(3))
        if let targetDay = weekdays.firstIndex(of: lastPrefix),
           let dow = DateHelpers.mondayIndex(for: today) {
            let offset = targetDay - dow
            return DateHelpers.daysFrom(today, offset: words[0] == "next" ? offset + 7 : (offset + 7) % 7)
        }

        if words.count >= 2 {
            let firstIsDigit = words[0].first?.isNumber == true
            let monthName = firstIsDigit ? words[1] : words[0]
            let dayToken = firstIsDigit ? words[0] : words[1]
            guard let mIdx = months.firstIndex(of: String(monthName.prefix(3))) else { return "" }
            let mNum = mIdx + 1
            let digits = dayToken.prefix(while: \.isNumber)
            guard let dayNum = Int(digits) else { return "" }
            if words.count > 2, matches(fourDigitsRe, in: words[2]) {
                return DateHelpers.validDate(String(format: "%@-%02d-%02d", words[2], mNum, dayNum))
            }
            guard let year = Int(today.prefix(4)) else { return "" }
            for off in 0...8 {
                let cand = DateHelpers.validDate(String(format: "%04d-%02d-%02d", year + off, mNum, dayNum))
                if !cand.isEmpty && cand >= today { return cand }
            }
        }
        return ""
    }

    private static func extractDueTime(_ phrase: String) -> String {
        let normalized = phrase.trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased()
            .replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression)

        if let m = firstMatch(ampmRe, in: normalized),
           let hStr = group(m, 1, in: normalized),
           let mer = group(m, 3, in: normalized),
           var hour = Int(hStr) {
            let minute = group(m, 2, in: normalized).flatMap(Int.init) ?? 0
            if (1...12).contains(hour) && (0...59).contains(minute) {
                let isPm = mer.hasPrefix("p")
                if isPm && hour < 12 { hour += 12 }
                if !isPm && hour == 12 { hour = 0 }
                return String(format: "%02d:%02d", hour, minute)
            }
            return ""
        }

        if let m = firstMatch(h24Re, in: normalized),
           let hStr = group(m, 1, in: normalized),
           let mStr = group(m, 2, in: normalized),
           let hour = Int(hStr), let minute = Int(mStr),
           (0...23).contains(hour), (0...59).contains(minute) {
            return String(format: "%02d:%02d", hour, minute)
        }

        if normalized.range(of: #"\bnoon\b"#, options: .regularExpression) != nil { return "12:00" }
        if normalized.range(of: #"\bmidnight\b"#, options: .regularExpression) != nil { return "23:59" }
        if normalized.range(of: #"\b(?:eod|cob|end of (?:(?:the|this) )?day|end of today)\b"#, options: .regularExpression) != nil { return "eod" }
        if normalized.range(of: #"\b(?:morning|first thing)\b"#, options: .regularExpression) != nil { return "morning" }
        if normalized.range(of: #"\bafternoon\b"#, options: .regularExpression) != nil { return "afternoon" }
        if normalized.range(of: #"\b(?:evening|tonight|night)\b"#, options: .regularExpression) != nil { return "evening" }
        return ""
    }

    public static func parse(_ text: String, today: String = DateHelpers.localDate()) -> ParsedCapture {
        let original = text.trimmingCharacters(in: .whitespacesAndNewlines)
        var title = original
        var space: TaskSpace?
        var due: String?
        var dueTime: String?
        var priority: TaskPriority?
        var minutes: Int?

        while !title.isEmpty {
            if let m = firstMatch(shorthandTailRe, in: title),
               let r = Range(m.range, in: title),
               r.lowerBound > title.startIndex,
               let tok = group(m, 1, in: title)?.lowercased() {
                var matched = false
                if tok.hasPrefix("#"), let sp = TaskSpace(rawValue: String(tok.dropFirst())) {
                    space = space ?? sp
                    matched = true
                } else if tok.hasPrefix("!"), let pr = TaskPriority(rawValue: String(tok.dropFirst())) {
                    priority = priority ?? pr
                    matched = true
                } else if tok.hasPrefix("p") {
                    let pr: TaskPriority = tok == "p1" ? .high : (tok == "p3" ? .low : .normal)
                    priority = priority ?? pr
                    matched = true
                } else if tok.hasSuffix("m"), let mins = Int(tok.dropLast()), (1...480).contains(mins) {
                    minutes = minutes ?? mins
                    matched = true
                }
                if matched {
                    title = String(title[..<r.lowerBound]).trimmingCharacters(in: .whitespacesAndNewlines)
                    continue
                }
            }

            if let m = firstMatch(priorityTailRe, in: title),
               let r = Range(m.range, in: title),
               r.lowerBound > title.startIndex {
                let prefixText = String(title[..<r.lowerBound])
                if !matches(priorityGuardRe, in: prefixText),
                   let pText = group(m, 1, in: title) ?? group(m, 2, in: title) ?? group(m, 3, in: title) {
                    priority = priority ?? capturePriority(pText)
                    title = prefixText.trimmingCharacters(in: .whitespacesAndNewlines)
                    continue
                }
            }

            if let m = firstMatch(spaceTailRe, in: title),
               let r = Range(m.range, in: title),
               r.lowerBound > title.startIndex {
                let prefixText = String(title[..<r.lowerBound]).trimmingCharacters(in: .whitespacesAndNewlines)
                if matches(twoWordsRe, in: prefixText),
                   let spStr = group(m, 1, in: title)?.lowercased(),
                   let sp = TaskSpace(rawValue: spStr) {
                    space = space ?? sp
                    title = prefixText
                    continue
                }
            }

            if let m = firstMatch(dateTailRe, in: title),
               let r = Range(m.range, in: title),
               r.lowerBound > title.startIndex,
               let phrase = group(m, 2, in: title) {
                let cue = group(m, 1, in: title)
                let prefixText = String(title[..<r.lowerBound])
                if !(cue == nil && matches(dateGuardRe, in: prefixText)) {
                    let parsedDue = captureDate(phrase, today: today)
                    if !parsedDue.isEmpty {
                        var finalDue = parsedDue
                        var finalTime = extractDueTime(phrase)
                        if cue?.lowercased() == "before" {
                            finalDue = DateHelpers.daysFrom(parsedDue, offset: -1)
                            finalTime = ""
                        }
                        due = due ?? finalDue
                        if !finalTime.isEmpty { dueTime = dueTime ?? finalTime }
                        title = prefixText.trimmingCharacters(in: .whitespacesAndNewlines)
                        continue
                    }
                }
            }
            break
        }

        while !title.isEmpty {
            guard let m = firstMatch(capturePrefixRe, in: title),
                  let r = Range(m.range, in: title),
                  r.upperBound < title.endIndex
            else { break }

            if let spStr = group(m, 1, in: title)?.lowercased(), let sp = TaskSpace(rawValue: spStr) {
                space = space ?? sp
            } else if let pStr = group(m, 2, in: title) {
                priority = priority ?? capturePriority(pStr)
            } else if let phrase = group(m, 4, in: title) {
                let cue = group(m, 3, in: title)
                let parsedDue = captureDate(phrase, today: today)
                if parsedDue.isEmpty { break }
                var finalDue = parsedDue
                var finalTime = extractDueTime(phrase)
                if cue?.lowercased() == "before" {
                    finalDue = DateHelpers.daysFrom(parsedDue, offset: -1)
                    finalTime = ""
                }
                due = due ?? finalDue
                if !finalTime.isEmpty { dueTime = dueTime ?? finalTime }
            }
            title = String(title[r.upperBound...])
        }

        return ParsedCapture(
            title: String(title.prefix(140)),
            space: space,
            due: due,
            dueTime: dueTime,
            priority: priority,
            minutes: minutes
        )
    }
}

// Voice batches are create-only. A transcript can never change an existing task.
public struct VoiceResult: Decodable, Sendable {
    public let text: String
    private let actions: [Action]?
    private struct Action: Decodable, Sendable {
        let kind: String
        let fields: Fields
    }
    private struct Fields: Decodable, Sendable {
        let title, due, dueTime, plan, notes: String?
        let space: TaskSpace?
        let priority: TaskPriority?
        let minutes: Int?
        let steps: [String]?
    }

    public init(text: String) {
        self.text = text
        actions = nil
    }

    public func tasks(today: String, space: TaskSpace = .inbox, due: String = "", plan: String = "") -> [DaylineTask] {
        guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return [] }
        let local = CaptureParser.parseVoice(text, today: today)
        func makeTask(_ p: ParsedCapture, _ fields: Fields? = nil) -> DaylineTask {
            let date = p.due ?? due
            let planned = fields?.plan ?? (date.isEmpty || date == today ? plan : "")
            return DaylineTask(title: p.title, space: p.space ?? space,
                due: date.isEmpty && p.dueTime != nil ? today : date, dueTime: p.dueTime ?? "",
                plan: planned, priority: p.priority ?? .normal, minutes: p.minutes,
                notes: fields?.notes ?? "", steps: (fields?.steps ?? []).map { TaskStep(title: $0) })
        }
        guard let actions, !actions.isEmpty, actions.count <= 8,
              actions.allSatisfy({ $0.kind == "create" && $0.fields.title?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false })
        else {
            if let actions, actions.contains(where: { $0.kind != "create" }) { return [] }
            return local.map { makeTask($0) }
        }
        if actions.count < local.count { return local.map { makeTask($0) } }
        return actions.enumerated().map { index, action in
            let f = action.fields
            let hint = local.count == actions.count ? local[index] : nil
            let day = DateHelpers.validDate(f.due ?? "")
            let time = DateHelpers.validDueTime(f.dueTime ?? "")
            return makeTask(ParsedCapture(title: f.title ?? "", space: f.space ?? hint?.space,
                due: day.isEmpty ? hint?.due : day, dueTime: time.isEmpty ? hint?.dueTime : time,
                priority: f.priority ?? hint?.priority, minutes: f.minutes ?? hint?.minutes), f)
        }
    }
}

extension CaptureParser {
    // Split only where a new action starts. Preserve noun lists like “buy milk and eggs”.
    private static let actionVerb = #"call|text|email|e-mail|phone|write|finish|send|buy|pick up|drop off|collect|book|schedule|reschedule|clean|fix|pay|check|read|go|order|prepare|submit|review|update|follow up|renew|file|make|do|take|bring|get|meet|cancel|return|reply|contact|find|wash|walk|water|start|complete|print|sign|plan|draft|arrange|visit|talk|confirm|change|pack|replace|remind|set up|cook|deliver|research|upload|download|organize|create|ask|register|refill|run|work on"#
    private static let voiceLead = #"(?:(?:please\s+)?(?:i\s+(?:need|want|have)\s+to\s+|remind me to\s+|don['’]t forget to\s+|please\s+))"#
    private static let batchSeparator = makeRegex(
        #"\s*(?:[;\n]+|(?:,\s*)?\b(?:and\s+)?(?:next task|new task)\b[:,]?|(?:[,!?]|\.(?!\d)|\b(?:and then|and also|then|and|also)\b)\s*(?:and\s+)?(?=(?:(?:\#(coreDayPattern))[, ]+\s*)?(?:\#(voiceLead))?(?:\#(actionVerb))\b))\s*"#
    )
    private static let spokenDate = makeRegex(#"^(?:(?:on|by)\s+)?(\#(coreDayPattern))\b[,:]?\s+(?=\#(voiceLead)|(?:\#(actionVerb))\b)"#)
    private static let spokenTime = makeRegex(#"\s+(?:at|by|before)\s+(noon|midnight|\#(clockTimePattern))$"#)
    private static let spokenDuration = makeRegex(#"\s+(?:for\s+)?(\d{1,3})\s*(?:minutes?|mins?)$"#)
    private static let spokenPriority = makeRegex(#"^(\#(priorityPhrasePattern))[,:]?\s+(?=(?:\#(actionVerb))\b)"#)
    private static let personalWords = makeRegex(#"\b(?:dentist|doctor|groceries|grocery|laundry|pharmacy|vet|daycare|prescription|personal|kids|pediatrician)\b"#)
    private static let workWords = makeRegex(#"\b(?:quarterly report|client|expense report|standup|proposal|team meeting|payroll|sprint|roadmap|coworker|colleague)\b"#)

    public static func parseVoice(_ text: String, today: String) -> [ParsedCapture] {
        let trim = CharacterSet.whitespacesAndNewlines.union(CharacterSet(charactersIn: ",.?!:;"))
        let input = text.trimmingCharacters(in: trim)
        let shared = firstMatch(spokenDate, in: input).flatMap { group($0, 1, in: input) }
            .map { captureDate($0, today: today) }
        let parts = batchSeparator.stringByReplacingMatches(in: input, range: NSRange(input.startIndex..., in: input), withTemplate: "\n")
        return parts.split(separator: "\n").compactMap { raw in
            var line = String(raw).trimmingCharacters(in: trim)
            var day = shared
            if let match = firstMatch(spokenDate, in: line), let date = group(match, 1, in: line),
               let range = Range(match.range, in: line) {
                day = captureDate(date, today: today)
                line.removeSubrange(range)
            }
            line = line.replacingOccurrences(of: #"(?i)^(?:\#(voiceLead))+"#, with: "", options: .regularExpression)
            var time: String?
            var estimate: Int?
            var priority: TaskPriority?
            if let m = firstMatch(spokenPriority, in: line),
               let label = group(m, 1, in: line), let range = Range(m.range, in: line) {
                priority = capturePriority(label)
                line.removeSubrange(range)
            }
            // Peel off spoken modifiers in either order, including "before noon" on a shared day.
            var result = ParsedCapture(title: line)
            while !line.isEmpty {
                let previous = line
                if let m = firstMatch(spokenDuration, in: line), let n = group(m, 1, in: line).flatMap(Int.init),
                   (1...480).contains(n), let r = Range(m.range, in: line) {
                    estimate = n
                    line.removeSubrange(r)
                } else if let m = firstMatch(spokenTime, in: line), let label = group(m, 1, in: line),
                          let r = Range(m.range, in: line), !extractDueTime(label).isEmpty {
                    time = extractDueTime(label)
                    line.removeSubrange(r)
                } else if let r = line.range(of: #"(?i)\s+after work$"#, options: .regularExpression) {
                    time = "evening"
                    line.removeSubrange(r)
                } else {
                    let p = parse(line, today: today)
                    result.due = result.due ?? p.due
                    result.space = result.space ?? p.space
                    result.priority = result.priority ?? p.priority
                    result.minutes = result.minutes ?? p.minutes
                    result.dueTime = result.dueTime ?? p.dueTime
                    line = p.title
                }
                line = line.trimmingCharacters(in: trim)
                if previous == line { break }
            }
            guard line.rangeOfCharacter(from: .alphanumerics) != nil else { return nil }
            result.title = line
            result.dueTime = result.dueTime ?? time
            result.due = result.due ?? day ?? (result.dueTime == nil ? nil : today)
            result.minutes = result.minutes ?? estimate
            result.priority = result.priority ?? priority
            if result.space == nil {
                if matches(personalWords, in: line) { result.space = .personal }
                else if matches(workWords, in: line) { result.space = .work }
            }
            return result
        }
    }
}
