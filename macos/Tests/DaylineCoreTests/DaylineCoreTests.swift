import AVFoundation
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

    static func main() async {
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

        let spoken = "Tomorrow I need to call the dentist, finish the quarterly report before noon, and pick up groceries after work."
        expectEqual(CaptureParser.parseVoice(spoken, today: today), [
            ParsedCapture(title: "call the dentist", space: .personal, due: "2026-12-08"),
            ParsedCapture(title: "finish the quarterly report", space: .work, due: "2026-12-08", dueTime: "12:00"),
            ParsedCapture(title: "pick up groceries", space: .personal, due: "2026-12-08", dueTime: "evening")
        ], "Spoken list with shared tomorrow and two time windows")
        expectEqual(CaptureParser.parseVoice("Buy milk and eggs and call Alex at 3 PM", today: today), [
            ParsedCapture(title: "Buy milk and eggs"),
            ParsedCapture(title: "call Alex", due: today, dueTime: "15:00")
        ], "Keep noun lists together")
        expectEqual(CaptureParser.parseVoice("Call Alex tomorrow. Send report Friday for work.", today: today), [
            ParsedCapture(title: "Call Alex", due: "2026-12-08"),
            ParsedCapture(title: "Send report", space: .work, due: "2026-12-11")
        ], "Voice sentence boundaries and independent dates")
        expectEqual(CaptureParser.parseVoice("High priority send the proposal for 25 minutes then buy tea", today: today), [
            ParsedCapture(title: "send the proposal", space: .work, priority: .high, minutes: 25),
            ParsedCapture(title: "buy tea")
        ], "Spoken priority and estimate")
        expectEqual(CaptureParser.parseVoice("  ", today: today), [], "No task from silence")
        let batch = VoiceResult(text: spoken).tasks(today: today, plan: today)
        expectEqual(Set(batch.map(\.id)).count, 3, "Independent tasks from one recording")
        expectTrue(batch.allSatisfy { $0.plan.isEmpty }, "No Today plan on future tasks")
        let cloudJSON = #"{"text":"Prepare deck and book lunch","actions":[{"kind":"create","fields":{"title":"Prepare deck","space":"work","priority":"high","minutes":25}},{"kind":"create","fields":{"title":"Book lunch","due":"2026-12-08"}}]}"#
        let cloud = try? JSONDecoder().decode(VoiceResult.self, from: Data(cloudJSON.utf8))
        expectEqual(cloud?.tasks(today: today).first?.minutes, 25, "Combined recording metadata")
        expectEqual(cloud?.tasks(today: today).last?.due, "2026-12-08", "Combined recording second task")
        let update = #"{"text":"Move it","actions":[{"kind":"update","fields":{"title":"Move it"}}]}"#
        let rejected = try? JSONDecoder().decode(VoiceResult.self, from: Data(update.utf8))
        expectEqual(rejected?.tasks(today: today), [], "A voice capture cannot overwrite a task")

        let server = "https://example.invalid/dayline/"
        for provider in [VoiceCaptureProvider.gemini, .openai] {
            expectEqual(provider.localReason(server: server, available: true, recentFailure: nil), nil, "Configured cloud")
            expectEqual(provider.localReason(server: server, available: nil, recentFailure: nil), nil, "Try while loading")
            expectEqual(provider.localReason(server: server, available: false, recentFailure: nil), .missingKey, "Skip upload without a key")
            expectEqual(provider.localReason(server: "", available: nil, recentFailure: nil), .noServer, "Offline setup")
            expectEqual(provider.localReason(server: server, available: true, recentFailure: .billing), .billing, "Skip depleted account")
        }
        expectEqual(VoiceCaptureProvider.device.localReason(server: "", available: false, recentFailure: .billing), nil, "Local stays local")
        expectEqual(VoiceProblem(code: "key_rejected", status: 403), .rejected, "Access denied")
        expectEqual(VoiceProblem(code: nil, status: 429), .rateLimit, "Rate limit")
        expectEqual(VoiceProblem(code: "private provider data", status: 502), .unavailable, "Drop upstream details")
        var wav = Data(repeating: 0, count: 44)
        expectTrue(SpeechCoordinator.recoveryBuffer(wav) == nil, "Reject empty audio")
        wav.append(contentsOf: [0, 64, 0, 192, 0, 128])
        let recovered = SpeechCoordinator.recoveryBuffer(wav)
        expectEqual(recovered?.format.sampleRate, 16000, "Replay sample rate")
        expectEqual(recovered?.frameLength, 3, "Replay without WAV header")
        expectEqual(recovered?.floatChannelData?[0][0], 0.5, "Positive PCM sample")
        expectEqual(recovered?.floatChannelData?[0][1], -0.5, "Negative PCM sample")
        expectEqual(recovered?.floatChannelData?[0][2], -1, "Minimum PCM sample")
        let recoveredTasks = VoiceResult(text: "Call Alex tomorrow and send the report Friday for work").tasks(today: today)
        expectEqual(recoveredTasks.map(\.due), ["2026-12-08", "2026-12-11"], "Recover both dates locally")
        expectEqual(recoveredTasks.last?.space, .work, "Recover work category locally")

        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [VoiceFixture.self]
        let session = URLSession(configuration: config)
        let api = DaylineAPIClient(baseURL: server, session: session)
        for provider in [VoiceCaptureProvider.gemini, .openai] {
            do {
                _ = try await api.transcribeAudio(wavData: wav, provider: provider)
                expectTrue(false, "Expected a cloud error")
            } catch {
                expectEqual(error as? VoiceProblem, provider == .gemini ? .billing : .missingKey, "Live error contract")
            }
            let successful = DaylineAPIClient(baseURL: server + "success/", session: session)
            let result = try? await successful.transcribeAudio(wavData: wav, provider: provider)
            expectEqual(result?.tasks(today: today).first?.title, "Call Alex", "Process cloud voice response")
            let status = try? await api.saveCaptureKey("test-only-placeholder-value", provider: provider)
            expectEqual(status?.personalKeys[provider.rawValue], true, "Key saved for correct provider")
        }
        do {
            let unsafe = DaylineAPIClient(baseURL: "http://example.invalid/dayline/", session: session)
            _ = try await unsafe.saveCaptureKey("test-only-placeholder-value", provider: .openai)
            expectTrue(false, "Disallow cleartext API keys")
        } catch DaylineAPIError.invalidURL {} catch { expectTrue(false, "Reject before networking") }
        session.invalidateAndCancel()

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

        let business = DaylineTask(id: "work", title: "Work", space: .work, due: today)
        let personal = DaylineTask(id: "home", title: "Home", space: .personal, due: today)
        let workday = NextUpContext(today: today, minute: 600)
        expectEqual(workday.recommend([personal, business]), business, "Work hours")
        expectEqual(NextUpContext(today: today, minute: 1120).recommend([business, personal]), personal, "Personal hours")
        expectEqual(NextUpContext(today: today, minute: 600, workStart: 11).recommend([business, personal]), personal, "Custom work hours")
        expectEqual(NextUpContext(today: today, minute: 600, skips: ["work": 2]).recommend([business, personal]), personal, "Repeated skip penalty")
        expectEqual(workday.recommend([business, personal], excluding: ["work"]), personal, "Skip current task")
        expectEqual(NextUpContext(today: today, minute: 600, energy: .light).recommend([deepWork, quickWin]), quickWin, "Next Up energy")
        let shortGap = NextUpContext(today: today, minute: 600, freeMinutes: 20)
        expectEqual(shortGap.recommend([deepWork, quickWin]), quickWin, "Fits meeting gap")
        let urgent = DaylineTask(title: "Deadline", due: today, dueTime: "10:25", minutes: 30)
        expectEqual(shortGap.recommend([urgent, quickWin]), urgent, "Urgent deadline overrides meeting gap")
        expectTrue(shortGap.reasons(for: urgent).contains("Due in 25m"), "Exact time explanation")
        let now = Date()
        let busy = DateInterval(start: now.addingTimeInterval(1500), duration: 1800)
        expectEqual(NextUpContext.availableMinutes(now: now, busy: [busy]), 25, "Calendar gap")
        expectEqual(NextUpContext.availableMinutes(now: now, busy: []), nil, "Unknown availability")
        expectEqual(NextUpContext.availableMinutes(now: busy.start, busy: [busy]), 0, "Ongoing event")
        let moved = urgent.planned(on: "2026-12-09")
        expectEqual(moved.calendarDay, "2026-12-09", "Drop moves calendar entry")
        expectEqual(moved.due, urgent.due, "Planning keeps due date")
        expectEqual(moved.dueTime, urgent.dueTime, "Planning keeps time")
        expectEqual(moved.planned(on: "invalid"), moved, "Reject invalid plan")
        expectEqual(workday.recommend([moved, business]), business, "Respect deferred task")
        expectEqual(SyncEngine.trackTaskChanges(previousTasks: [], nextTasks: batch, currentSync: SyncState()).pending.count, 3, "Batch queues all tasks for sync")

        expectEqual(workday.recommend([moved]), nil, "Never immediately re-suggest the only deferred task")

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

private final class VoiceFixture: URLProtocol, @unchecked Sendable {
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func stopLoading() {}
    override func startLoading() {
        guard let url = request.url, request.httpMethod == "POST" else {
            client?.urlProtocol(self, didFailWithError: URLError(.badURL))
            return
        }
        let reply: (Int, String)
        switch (url.path, url.query) {
        case ("/dayline/api/dictation", "provider=gemini"):
            reply = (402, #"{"code":"billing"}"#)
        case ("/dayline/api/dictation", "provider=openai"):
            reply = (503, #"{"code":"missing_key"}"#)
        case ("/dayline/success/api/dictation", _):
            reply = (200, #"{"text":"Call Alex","actions":[{"kind":"create","fields":{"title":"Call Alex"}}]}"#)
        case ("/dayline/api/capture-keys", nil):
            reply = (200, #"{"canSaveKeys":true,"personalKeys":{"openai":true,"gemini":true},"providers":{"openai":true,"gemini":true}}"#)
        default: reply = (404, "{}")
        }
        let response = HTTPURLResponse(url: url, statusCode: reply.0, httpVersion: nil, headerFields: nil)!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Data(reply.1.utf8))
        client?.urlProtocolDidFinishLoading(self)
    }
}
