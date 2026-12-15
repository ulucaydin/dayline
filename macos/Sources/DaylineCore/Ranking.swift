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

    public static func recommendationReasons(_ task: DaylineTask, today: String, energy: EnergyMode = .any) -> [String] {
        var reasons: [String] = []
        if !task.due.isEmpty {
            let days = DateHelpers.dateDistance(from: today, to: task.due)
            if days < 0 { reasons.append("Past due") }
            else if days == 0 { reasons.append("Due today") }
            else if days == 1 { reasons.append("Due tomorrow") }
        }
        if task.priority == .high { reasons.append("High priority") }
        if energy == .light, let mins = task.minutes, mins <= 15 {
            reasons.append("Quick \(mins)m win")
        } else if let mins = task.minutes, mins <= 10 {
            reasons.append("\(mins)m quick win")
        }
        if task.plan == today && reasons.isEmpty {
            reasons.append("Planned for today")
        }
        return Array(reasons.prefix(2))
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
