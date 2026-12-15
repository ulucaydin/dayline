import Foundation

public enum SmartRanker {
    public static func isToday(_ task: DaylineTask, today: String) -> Bool {
        (!task.due.isEmpty && task.due <= today) || (!task.plan.isEmpty && task.plan <= today)
    }

    public static func nextDate(_ task: DaylineTask) -> String {
        if !task.due.isEmpty && !task.plan.isEmpty {
            return task.due < task.plan ? task.due : task.plan
        }
        return !task.due.isEmpty ? task.due : task.plan
    }

    public static func smartScore(_ task: DaylineTask, today: String, energy: EnergyMode = .any) -> Int {
        let days = task.due.isEmpty ? Int.max : DateHelpers.dateDistance(from: today, to: task.due)
        let urgency: Int
        if days < 0 {
            urgency = 150 + min(14, -days)
        } else if days == 0 {
            urgency = 95
        } else if days == 1 {
            urgency = 30
        } else if days <= 3 {
            urgency = 14
        } else {
            urgency = 0
        }

        let planned = (!task.plan.isEmpty && task.plan <= today) ? 8 : 0
        let quick = (task.minutes ?? 999) <= 15 ? 6 : 0
        var timeUrgency = 0
        if days == 0 && !task.dueTime.isEmpty {
            let mins = DateHelpers.dueTimeSortMinutes(task.dueTime)
            if mins < 720 { timeUrgency = 8 }
            else if mins < 1020 { timeUrgency = 4 }
            else { timeUrgency = 1 }
        }

        var energyFit = 0
        if energy == .light, let mins = task.minutes {
            if mins <= 10 { energyFit = 38 }
            else if mins <= 20 { energyFit = 12 }
            else { energyFit = -16 }
        }

        return urgency + task.priority.scoreWeight + planned + quick + timeUrgency + energyFit
    }

    public static func orderTasks(
        _ tasks: [DaylineTask],
        today: String,
        energy: EnergyMode = .any,
        sort: SortMode = .smart
    ) -> [DaylineTask] {
        tasks.sorted { a, b in
            let ndA = nextDate(a).isEmpty ? "9999-99-99" : nextDate(a)
            let ndB = nextDate(b).isEmpty ? "9999-99-99" : nextDate(b)
            let tmA = DateHelpers.dueTimeSortMinutes(a.dueTime)
            let tmB = DateHelpers.dueTimeSortMinutes(b.dueTime)
            let scA = smartScore(a, today: today, energy: energy)
            let scB = smartScore(b, today: today, energy: energy)
            let minA = a.minutes ?? 9999
            let minB = b.minutes ?? 9999

            switch sort {
            case .date:
                if ndA != ndB { return ndA < ndB }
                if tmA != tmB { return tmA < tmB }
                if scA != scB { return scA > scB }
                return a.createdAt < b.createdAt
            case .quick:
                if minA != minB { return minA < minB }
                if scA != scB { return scA > scB }
                return a.createdAt < b.createdAt
            case .newest:
                return a.createdAt > b.createdAt
            case .smart:
                if scA != scB { return scA > scB }
                if ndA != ndB { return ndA < ndB }
                if tmA != tmB { return tmA < tmB }
                return a.createdAt < b.createdAt
            }
        }
    }
}

public struct NextUpContext: Sendable {
    public let today: String
    let minute: Int
    let working: Bool
    let energy: EnergyMode
    let freeMinutes: Int?
    let skips: [String: Int]

    public init(today: String, minute: Int, workStart: Int = 9, workEnd: Int = 17,
                energy: EnergyMode = .any, freeMinutes: Int? = nil, skips: [String: Int] = [:]) {
        self.today = today
        self.minute = minute
        self.working = (DateHelpers.mondayIndex(for: today) ?? 6) < 5 && minute >= workStart * 60 && minute < workEnd * 60
        self.energy = energy
        self.freeMinutes = freeMinutes
        self.skips = skips
    }

    public static func availableMinutes(now: Date, busy: [DateInterval]) -> Int? {
        busy.filter { $0.end > now && $0.duration > 0 }.map {
            max(0, Int($0.start.timeIntervalSince(now) / 60))
        }.min()
    }

    private func assessment(_ task: DaylineTask) -> (score: Int, reasons: [String]) {
        var score = SmartRanker.smartScore(task, today: today, energy: energy)
        var reasons: [String] = []
        let remaining = DateHelpers.dueTimeSortMinutes(task.dueTime) - minute
        let timed = task.due == today && !task.dueTime.isEmpty
        let urgent = timed && remaining <= max(60, (task.minutes ?? 15) + 15)
        if timed {
            if remaining <= 0 {
                score += 78
                reasons.append(remaining == 0 ? "Due now" : "Past due")
            } else {
                score += urgent ? 130 : (remaining <= 180 ? 44 : 0)
                reasons.append(DateHelpers.isClockTime(task.dueTime)
                    ? "Due in \(DateHelpers.formatDuration(remaining))"
                    : "Due \(DateHelpers.dueTimeText(task.dueTime).lowercased())")
            }
        } else if !task.due.isEmpty && task.due < today {
            reasons.append("Past due")
        } else if task.due == today {
            reasons.append("Due today")
        }
        if task.priority == .high { reasons.append("High priority") }
        if let free = freeMinutes, free > 0, free <= 180, let minutes = task.minutes {
            if minutes <= free {
                score += 32
                reasons.append("\(DateHelpers.formatDuration(free)) before next event")
            } else if !urgent {
                score -= 57
            }
        }
        if energy == .light, let minutes = task.minutes, minutes <= 15 {
            reasons.append("Light · quick win")
        }
        if task.space == (working ? .work : .personal) {
            score += 16
            reasons.append(working ? "Work hours" : "Personal time")
        }
        let skipped = skips[task.id, default: 0]
        if !urgent { score -= min(3, skipped) * 15 }
        if reasons.isEmpty {
            if task.plan == today { reasons.append("Planned for today") }
            else if !task.due.isEmpty { reasons.append("Due \(DateHelpers.dateText(task.due, today: today))") }
            else if let m = task.minutes, m <= 15 { reasons.append("Quick win") }
        }
        return (score, Array(reasons.prefix(3)))
    }

    public func reasons(for task: DaylineTask) -> [String] { assessment(task).reasons }

    public func recommend(_ tasks: [DaylineTask], excluding: Set<String> = []) -> DaylineTask? {
        let candidates = tasks.filter { !$0.sample && !$0.isCompleted && !excluding.contains($0.id) }
        let ready = candidates.filter { $0.plan.isEmpty || $0.plan <= today }
        let scheduled = ready.filter { SmartRanker.isToday($0, today: today) }
        let choices = scheduled.isEmpty ? ready : scheduled
        return choices.map { ($0, assessment($0).score) }.max {
            if $0.1 != $1.1 { return $0.1 < $1.1 }
            return $0.0.createdAt > $1.0.createdAt
        }?.0
    }
}

extension DaylineTask {
    public var calendarDay: String { plan.isEmpty ? due : plan }

    public func planned(on date: String) -> DaylineTask {
        guard date.isEmpty || !DateHelpers.validDate(date).isEmpty else { return self }
        var copy = self
        copy.plan = date
        return copy
    }
}
