import DaylineCore
import Foundation

@main
@MainActor
struct DaylineCoreTestRunner {
    static var failures = 0
    static var checks = 0

    static func expectEqual<T: Equatable>(_ actual: T, _ expected: T, _ label: String) {
        checks += 1
        if actual != expected {
            failures += 1
            fputs("FAIL: \(label)\n  actual:   \(actual)\n  expected: \(expected)\n", stderr)
        }
    }

    static func expectTrue(_ cond: Bool, _ label: String) {
        checks += 1
        if !cond {
            failures += 1
            fputs("FAIL: \(label)\n", stderr)
        }
    }

    static func main() {
        let today = "2026-12-07" // Monday

        let captureCases: [(String, ParsedCapture)] = [
            ("sign up for the trump account within the next 7 days",
             ParsedCapture(title: "sign up for the trump account", due: "2026-12-14")),
            ("sign up for the trump account within 7 days",
             ParsedCapture(title: "sign up for the trump account", due: "2026-12-14")),
            ("sign up for the trump account within next 7 days",
             ParsedCapture(title: "sign up for the trump account", due: "2026-12-14")),
            ("sign up for the trump account in the next 7 days",
             ParsedCapture(title: "sign up for the trump account", due: "2026-12-14")),
            ("sign up for the trump account within the next seven days",
             ParsedCapture(title: "sign up for the trump account", due: "2026-12-14")),
            ("sign up for the trump account within the next week",
             ParsedCapture(title: "sign up for the trump account", due: "2026-12-14")),
            ("sign up for the trump account within a week",
             ParsedCapture(title: "sign up for the trump account", due: "2026-12-14")),
            ("sign up for the trump account within the next 2 weeks",
             ParsedCapture(title: "sign up for the trump account", due: "2026-12-21")),
            ("Within the next 7 days: sign up for the trump account",
             ParsedCapture(title: "sign up for the trump account", due: "2026-12-14")),
            ("renew passport within the next month",
             ParsedCapture(title: "renew passport", due: "2027-01-07")),
            ("renew passport in 2 months",
             ParsedCapture(title: "renew passport", due: "2027-02-07")),
            ("Bartley presentation updates by tomorrow evening",
             ParsedCapture(title: "Bartley presentation updates", due: "2026-12-08", dueTime: "evening")),
            ("Bartley presentation updates by tomorrow morning",
             ParsedCapture(title: "Bartley presentation updates", due: "2026-12-08", dueTime: "morning")),
            ("Bartley presentation updates tomorrow afternoon",
             ParsedCapture(title: "Bartley presentation updates", due: "2026-12-08", dueTime: "afternoon")),
            ("Bartley presentation updates by tomorrow in the evening",
             ParsedCapture(title: "Bartley presentation updates", due: "2026-12-08", dueTime: "evening")),
            ("Bartley presentation updates by tomorrow at 5pm",
             ParsedCapture(title: "Bartley presentation updates", due: "2026-12-08", dueTime: "17:00")),
            ("Bartley presentation updates by tomorrow 9:30 am",
             ParsedCapture(title: "Bartley presentation updates", due: "2026-12-08", dueTime: "09:30")),
            ("Call Alex at 3pm",
             ParsedCapture(title: "Call Alex", due: "2026-12-07", dueTime: "15:00")),
            ("Call Alex by 14:30",
             ParsedCapture(title: "Call Alex", due: "2026-12-07", dueTime: "14:30")),
            ("Lunch with Sam tomorrow noon",
             ParsedCapture(title: "Lunch with Sam", due: "2026-12-08", dueTime: "12:00")),
            ("Bartley presentation updates by tomorrow evening #work p1 20m",
             ParsedCapture(title: "Bartley presentation updates", space: .work, due: "2026-12-08", dueTime: "evening", priority: .high, minutes: 20)),
            ("Bartley presentation updates by Friday morning",
             ParsedCapture(title: "Bartley presentation updates", due: "2026-12-11", dueTime: "morning")),
            ("Bartley presentation updates by end of day Friday",
             ParsedCapture(title: "Bartley presentation updates", due: "2026-12-11", dueTime: "eod")),
            ("Bartley presentation updates by EOD tomorrow",
             ParsedCapture(title: "Bartley presentation updates", due: "2026-12-08", dueTime: "eod")),
            ("Bartley presentation updates first thing tomorrow",
             ParsedCapture(title: "Bartley presentation updates", due: "2026-12-08", dueTime: "morning")),
            ("Bartley presentation updates by EOD",
             ParsedCapture(title: "Bartley presentation updates", due: "2026-12-07", dueTime: "eod")),
            ("Bartley presentation updates this evening",
             ParsedCapture(title: "Bartley presentation updates", due: "2026-12-07", dueTime: "evening")),
            ("Tomorrow morning: Bartley presentation updates",
             ParsedCapture(title: "Bartley presentation updates", due: "2026-12-08", dueTime: "morning")),
            ("Pay proterty taxes End of January 2027",
             ParsedCapture(title: "Pay proterty taxes", due: "2027-01-31")),
            ("Pay property taxes by the end of January 2027",
             ParsedCapture(title: "Pay property taxes", due: "2027-01-31")),
            ("Pay property taxes end of Jan 2027 #personal p1 15m",
             ParsedCapture(title: "Pay property taxes", space: .personal, due: "2027-01-31", priority: .high, minutes: 15)),
            ("Pay property taxes end of February 2028",
             ParsedCapture(title: "Pay property taxes", due: "2028-02-29")),
            ("Pay property taxes end of February 2027",
             ParsedCapture(title: "Pay property taxes", due: "2027-02-28")),
            ("Submit the expense report this week",
             ParsedCapture(title: "Submit the expense report", due: "2026-12-11")),
            ("Submit the expense report sometime this week",
             ParsedCapture(title: "Submit the expense report", due: "2026-12-11")),
            ("Submit the expense report next week",
             ParsedCapture(title: "Submit the expense report", due: "2026-12-18")),
            ("Submit my expenses by the end of this week",
             ParsedCapture(title: "Submit my expenses", due: "2026-12-11")),
            ("Submit my expenses by EOW #work 15m",
             ParsedCapture(title: "Submit my expenses", space: .work, due: "2026-12-11", minutes: 15)),
            ("Submit my expenses by the end of next week",
             ParsedCapture(title: "Submit my expenses", due: "2026-12-18")),
            ("Submit my expenses by the end of the day",
             ParsedCapture(title: "Submit my expenses", due: "2026-12-07", dueTime: "eod")),
            ("Close books by end of this month",
             ParsedCapture(title: "Close books", due: "2026-12-31")),
            ("Close books by EOM",
             ParsedCapture(title: "Close books", due: "2026-12-31")),
            ("Finalize budget next month",
             ParsedCapture(title: "Finalize budget", due: "2027-01-31")),
            ("Renew lease by end of 2027",
             ParsedCapture(title: "Renew lease", due: "2027-12-31")),
            ("Ship roadmap by end of Q1 2027",
             ParsedCapture(title: "Ship roadmap", due: "2027-03-31")),
            ("Prepare morning standup notes",
             ParsedCapture(title: "Prepare morning standup notes")),
            ("Fix night mode contrast",
             ParsedCapture(title: "Fix night mode contrast")),
            ("Evening reading list",
             ParsedCapture(title: "Evening reading list")),
            ("Fix video aspect ratio 16:9",
             ParsedCapture(title: "Fix video aspect ratio 16:9")),
            ("Notes from this week",
             ParsedCapture(title: "Notes from this week")),
        ]

        for (input, expected) in captureCases {
            expectEqual(CaptureParser.parse(input, today: today), expected, "parse(\(input))")
        }

        // Weekend rollover checks
        expectEqual(
            CaptureParser.parse("Submit expenses by the end of this week", today: "2026-12-12"),
            ParsedCapture(title: "Submit expenses", due: "2026-12-13"),
            "Saturday end-of-week -> Sunday"
        )
        expectEqual(
            CaptureParser.parse("Submit expenses by the end of the work week", today: "2026-12-12"),
            ParsedCapture(title: "Submit expenses", due: "2026-12-18"),
            "Saturday end-of-work-week -> next Friday"
        )

        // Smart ranking & Light energy
        let untimed = DaylineTask(id: "c", title: "Untimed", due: today, createdAt: 1)
        let evening = DaylineTask(id: "b", title: "Evening", due: today, dueTime: "evening", createdAt: 2)
        let morning = DaylineTask(id: "a", title: "Morning", due: today, dueTime: "morning", createdAt: 3)
        expectEqual(SmartRanker.orderTasks([untimed, evening, morning], today: today, sort: .smart).map(\.id), ["a", "b", "c"], "Chronological Today smart sort")

        let deepWork = DaylineTask(id: "deep", title: "Deep architecture review", due: today, priority: .high, minutes: 60, createdAt: 1)
        let quickWin = DaylineTask(id: "quick", title: "Approve PTO", due: today, priority: .normal, minutes: 5, createdAt: 2)
        expectEqual(SmartRanker.orderTasks([deepWork, quickWin], today: today, energy: .light, sort: .smart).map(\.id), ["quick", "deep"], "Light energy quick-win boost")

        // 3-way sync rebase + concurrent step toggle merge
        let step1 = TaskStep(id: "s1", title: "Draft outline", done: false)
        let step2 = TaskStep(id: "s2", title: "Review metrics", done: false)
        let base = DaylineTask(id: "t1", title: "Board deck", space: .work, due: "2026-12-10", priority: .normal, notes: "v1", steps: [step1, step2], createdAt: 1000, updatedAt: 1000)

        var local = base
        local.priority = .high
        local.steps[0].done = true
        local.updatedAt = 2000

        var remote = base
        remote.notes = "Added Q4 revenue"
        remote.steps[1].done = true
        remote.updatedAt = 1500

        let merged = SyncEngine.rebaseTask(base: base, local: local, remote: remote, allowRestore: false, ownChange: false)
        expectEqual(merged?.priority, .high, "Rebase preserves local priority")
        expectEqual(merged?.notes, "Added Q4 revenue", "Rebase preserves remote notes")
        expectEqual(merged?.steps[0].done, true, "Rebase merges local step 1 done")
        expectEqual(merged?.steps[1].done, true, "Rebase merges remote step 2 done")

        // Wire tombstone null encoding & ICS export
        let timed = DaylineTask(id: "timed-1", title: "Board call", space: .work, due: "2026-12-08", dueTime: "15:00", priority: .high, minutes: 45)
        let tracked = SyncEngine.trackTaskChanges(previousTasks: [timed], nextTasks: [], currentSync: SyncState(owner: "u@example.com", cursor: 3, versions: ["timed-1": 3], pending: []))
        let (_, body) = SyncEngine.makeRequest(sync: tracked)
        let json = (try? String(data: JSONEncoder().encode(body), encoding: .utf8)) ?? ""
        expectTrue(json.contains("\"task\":null"), "Tombstone delete encodes explicit null")

        let ics = CalendarExporter.buildICS(tasks: [timed])
        expectTrue(ics.contains("DTSTART:20261208T150000"), "Timed ICS start")
        expectTrue(ics.contains("DTEND:20261208T154500"), "Timed ICS end")
        expectTrue(ics.contains("UID:dayline-timed-1@dayline.app"), "ICS UID")

        if failures > 0 {
            fputs("DaylineCoreTests FAILED (\(failures) of \(checks) checks).\n", stderr)
            exit(1)
        }
        print("DaylineCoreTests passed (\(checks) parser, ranking, sync rebase & ICS checks).")
    }
}
