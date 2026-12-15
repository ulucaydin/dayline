import AppKit
import DaylineCore
import Foundation
import EventKit
import Network
import Observation
@preconcurrency import UserNotifications

enum SidebarView: String, CaseIterable, Identifiable, Sendable {
    case today
    case inbox
    case calendar
    case upcoming
    case completed
    case work
    case personal

    var id: String { rawValue }

    var label: String {
        switch self {
        case .today: return "Today"
        case .inbox: return "Inbox"
        case .calendar: return "Calendar"
        case .upcoming: return "Upcoming"
        case .completed: return "Completed"
        case .work: return "Work"
        case .personal: return "Personal"
        }
    }

    var icon: String {
        switch self {
        case .today: return "sun.max"
        case .inbox: return "tray"
        case .calendar: return "calendar"
        case .upcoming: return "list.bullet"
        case .completed: return "checkmark.circle"
        case .work: return "briefcase"
        case .personal: return "house"
        }
    }

    var description: String {
        switch self {
        case .today: return ""
        case .inbox: return "Capture fast, sort when you have a clear minute."
        case .calendar: return "See tasks day by day and sync Dayline items with Google Calendar."
        case .upcoming: return "What’s scheduled ahead."
        case .completed: return "Everything you’ve finished."
        case .work: return "Decisions, projects, and follow-ups for work."
        case .personal: return "Errands, health, and personal priorities."
        }
    }
}

@Observable
@MainActor
final class DaylineStore {
    // Workspace state
    var tasks: [DaylineTask] = []
    var energy: EnergyMode = .any
    var sort: SortMode = .smart
    var todaySpaceFilter: TaskSpace? = nil
    var focusMinutes: Int = 15
    var voiceProvider: VoiceCaptureProvider = .device
    var globalHotkeyEnabled: Bool = true
    var serverURL: String = ""

    // Navigation & transient UI state
    var activeView: SidebarView = .today
    var today: String = DateHelpers.localDate()
    var calendarMonth: String = String(DateHelpers.localDate().prefix(7))
    var selectedCalendarDate: String = DateHelpers.localDate()
    var skippedNextUpIds: Set<String> = []
    private var skips: [String: Int] = [:]
    let dragSession = UUID()
    var selectedTaskID: String?
    var voiceLimit = UserDefaults.standard.object(forKey: "voiceMinutes") as? Int ?? 5 {
        didSet { UserDefaults.standard.set(voiceLimit, forKey: "voiceMinutes") }
    }
    var workStart = UserDefaults.standard.object(forKey: "workStart") as? Int ?? 9 {
        didSet { UserDefaults.standard.set(workStart, forKey: "workStart") }
    }
    var workEnd = UserDefaults.standard.object(forKey: "workEnd") as? Int ?? 17 {
        didSet { UserDefaults.standard.set(workEnd, forKey: "workEnd") }
    }
    private(set) var useBusyTimes = UserDefaults.standard.bool(forKey: "useBusyTimes")
    private(set) var calendarAccessDenied = false
    private var busyIntervals: [DateInterval] = []
    private var currentTime = Date()
    private let availability = CalendarAvailability()
    private var calendarRefresh: Task<Void, Never>?
    var openVoice: ((TaskSpace, String, String) -> Void)?
    private(set) var changeNumber = 0
    var editingTask: DaylineTask? = nil
    var isSearchOpen: Bool = false
    var isFocusSheetOpen: Bool = false
    var toastMessage: String = ""
    var canUndo: Bool { !undoStack.isEmpty }

    // Focus timer state
    var focusSession: FocusSession? = nil
    var timerTick: Date = Date()

    // Sync & Integrations
    var syncState: SyncState = SyncState()
    var syncStatus: SyncStatusKind = .local
    var isOnline: Bool = true
    var gcalStatus: GCalStatus = GCalStatus()
    var isGCalSyncing: Bool = false
    var gcalError: String = ""
    private(set) var captureAvailability = CaptureAvailability()
    private var availabilityRevision = 0

    // Services
    let speech = SpeechCoordinator()
    var onHotkeyPreferenceChanged: ((Bool) -> Void)?
    var onMenuBarNeedsRefresh: (() -> Void)?

    // Internals
    private var undoStack: [[DaylineTask]] = []
    private var syncTimer: Timer?
    private var focusTimer: Timer?
    private var dayRolloverTimer: Timer?
    private var toastClearTask: Task<Void, Never>?
    private var syncInFlight = false
    private var syncRetrySeconds: TimeInterval = 2.0
    private let pathMonitor = NWPathMonitor()
    private let monitorQueue = DispatchQueue(label: "com.dayline.network")

    init() {
        let snapshot = LocalWorkspaceStore.load()
        self.tasks = snapshot.tasks
        self.energy = snapshot.energy
        self.focusMinutes = snapshot.focusMinutes
        self.voiceProvider = snapshot.voiceProvider
        self.globalHotkeyEnabled = snapshot.globalHotkeyEnabled
        self.syncState = snapshot.sync
        self.serverURL = ServerConfigLoader.savedServerURL()

        startNetworkMonitor()
        startTimers()
        if UserDefaults.standard.string(forKey: "skipDay") == today {
            skips = UserDefaults.standard.dictionary(forKey: "skipCounts") as? [String: Int] ?? [:]
        }
        refreshSchedule()
        if !serverURL.isEmpty {
            syncStatus = .connecting
            scheduleSync(delay: 0.2)
            refreshRemoteMetadata()
        }
    }

    // MARK: - Computed slices

    var openTasks: [DaylineTask] {
        tasks.filter { !$0.isCompleted && !$0.sample }
    }

    var inboxCount: Int {
        openTasks.filter { $0.space == .inbox }.count
    }

    var todayOpenTasks: [DaylineTask] {
        let base = openTasks.filter { SmartRanker.isToday($0, today: today) }
        return SmartRanker.orderTasks(base, today: today, energy: energy, sort: sort)
    }

    var todayFilteredTasks: [DaylineTask] {
        guard let filter = todaySpaceFilter else { return todayOpenTasks }
        return todayOpenTasks.filter { $0.space == filter }
    }

    var completedTodayTasks: [DaylineTask] {
        tasks.filter { task in
            guard let comp = task.completedAt else { return false }
            let day = DateHelpers.localDate(Date(timeIntervalSince1970: comp / 1000.0))
            return day == today
        }.sorted { ($0.completedAt ?? 0) > ($1.completedAt ?? 0) }
    }

    var upcomingSevenDays: [DaylineTask] {
        let cutoff = DateHelpers.daysFrom(today, offset: 7)
        return openTasks
            .filter {
                let d = SmartRanker.nextDate($0)
                return !d.isEmpty && d > today && d <= cutoff
            }
            .sorted { SmartRanker.nextDate($0) < SmartRanker.nextDate($1) }
    }

    var totalMinutesRemainingToday: Int {
        todayOpenTasks.compactMap(\.minutes).reduce(0, +)
    }

    var nextUpContext: NextUpContext {
        let clock = Calendar.current.dateComponents([.hour, .minute], from: currentTime)
        let gap = NextUpContext.availableMinutes(now: currentTime, busy: busyIntervals)
        return NextUpContext(today: today, minute: (clock.hour ?? 0) * 60 + (clock.minute ?? 0),
                             workStart: workStart, workEnd: workEnd, energy: energy,
                             freeMinutes: gap, skips: skips)
    }

    var suggestionPool: [DaylineTask] {
        openTasks.filter { ($0.plan.isEmpty || $0.plan <= today) && (todaySpaceFilter == nil || $0.space == todaySpaceFilter) }
    }

    var nextUpTask: DaylineTask? {
        if let focusedTask, !focusedTask.isCompleted { return focusedTask }
        return nextUpContext.recommend(suggestionPool, excluding: skippedNextUpIds)
            ?? nextUpContext.recommend(suggestionPool)
    }

    func setBusyTimes(_ enabled: Bool) {
        useBusyTimes = enabled
        UserDefaults.standard.set(enabled, forKey: "useBusyTimes")
        calendarAccessDenied = false
        busyIntervals = []
        refreshSchedule(requestAccess: enabled)
    }

    func refreshSchedule(requestAccess: Bool = false) {
        currentTime = Date()
        guard useBusyTimes, calendarRefresh == nil else { return }
        calendarRefresh = Task {
            let intervals = await availability.load(requestAccess: requestAccess)
            calendarRefresh = nil
            guard useBusyTimes else { return }
            calendarAccessDenied = intervals == nil
            busyIntervals = intervals ?? []
        }
    }

    var focusedTask: DaylineTask? {
        guard let sid = focusSession?.taskId else { return nil }
        return tasks.first { $0.id == sid }
    }

    // MARK: - Task Mutations

    private func commitTasks(_ next: [DaylineTask], recordUndo: Bool = true, toast: String? = nil) {
        if recordUndo {
            undoStack.append(tasks)
            if undoStack.count > 25 { undoStack.removeFirst() }
        }
        changeNumber += 1
        let prev = tasks
        tasks = next
        syncState = SyncEngine.trackTaskChanges(previousTasks: prev, nextTasks: next, currentSync: syncState)
        persist()
        scheduleSync(delay: 0.25)
        onMenuBarNeedsRefresh?()
        if let toast { showToast(toast) }
    }

    @discardableResult
    func addFromCapture(
        _ rawText: String,
        defaultSpace: TaskSpace = .inbox,
        defaultDue: String = "",
        defaultPlan: String = ""
    ) -> DaylineTask? {
        let trimmed = rawText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        let parsed = CaptureParser.parse(trimmed, today: today)
        let title = parsed.title.isEmpty ? trimmed : parsed.title
        let due = parsed.due ?? defaultDue
        let dueTime = parsed.dueTime ?? ""
        let resolvedDue = (!dueTime.isEmpty && due.isEmpty) ? today : due
        let task = DaylineTask(
            title: title,
            space: parsed.space ?? defaultSpace,
            due: resolvedDue,
            dueTime: dueTime,
            plan: defaultPlan,
            priority: parsed.priority ?? .normal,
            minutes: parsed.minutes
        )
        commitTasks([task] + tasks, toast: "Added “\(task.title)”")
        return task
    }

    func saveVoice(_ result: VoiceResult, space: TaskSpace, due: String, plan: String) -> [DaylineTask] {
        let added = result.tasks(today: today, space: space, due: due, plan: plan)
        if !added.isEmpty { commitTasks(added + tasks) }
        return added
    }

    // Keep edits received from other devices while the confirmation was visible.
    func undoCapture(_ batch: [DaylineTask], change: Int) {
        guard change == changeNumber, batch.allSatisfy({ tasks.contains($0) }) else {
            showToast("These tasks changed. Review them before removing."); return
        }
        let ids = Set(batch.map(\.id))
        _ = undoStack.popLast()
        commitTasks(tasks.filter { !ids.contains($0.id) }, recordUndo: false, toast: "Capture undone")
    }

    func updateTask(_ updated: DaylineTask, toast: String? = nil) {
        var copy = updated
        copy.updatedAt = DateHelpers.nowEpochMs()
        let next = tasks.map { $0.id == copy.id ? copy : $0 }
        commitTasks(next, toast: toast)
    }

    func toggleComplete(_ taskId: String) {
        guard let existing = tasks.first(where: { $0.id == taskId }) else { return }
        var copy = existing
        let now = DateHelpers.nowEpochMs()
        let markingDone = !copy.isCompleted
        copy.completedAt = markingDone ? now : nil
        copy.updatedAt = now
        if markingDone && focusSession?.taskId == taskId {
            stopFocusSession()
        }
        let next = tasks.map { $0.id == taskId ? copy : $0 }
        commitTasks(next, toast: markingDone ? "Completed “\(copy.title)”" : "Reopened “\(copy.title)”")
    }

    func planForToday(_ id: String) { reschedule(id, to: today) }

    func deferToTomorrow(_ id: String) { reschedule(id, to: DateHelpers.daysFrom(today, offset: 1)) }

    func reschedule(_ id: String, to date: String) {
        guard let task = tasks.first(where: { $0.id == id }) else { return }
        let updated = task.planned(on: date)
        guard updated != task else { return }
        if focusSession?.taskId == id && date > today { stopFocusSession() }
        let label = date.isEmpty ? "Plan cleared" : "Planned for \(DateHelpers.dateText(date, today: today))"
        updateTask(updated, toast: task.due.isEmpty ? label : label + " · Deadline unchanged")
    }

    func setPriority(_ id: String, _ value: TaskPriority) {
        guard var task = tasks.first(where: { $0.id == id }), task.priority != value else { return }
        task.priority = value
        updateTask(task, toast: "\(value.label) priority")
    }

    func deleteTask(_ taskId: String) {
        guard let existing = tasks.first(where: { $0.id == taskId }) else { return }
        if focusSession?.taskId == taskId { stopFocusSession() }
        if editingTask?.id == taskId { editingTask = nil }
        commitTasks(tasks.filter { $0.id != taskId }, toast: "Deleted “\(existing.title)”")
    }

    func toggleStep(taskId: String, stepId: String) {
        guard var copy = tasks.first(where: { $0.id == taskId }) else { return }
        copy.steps = copy.steps.map { step in
            guard step.id == stepId else { return step }
            var s = step
            s.done.toggle()
            return s
        }
        copy.updatedAt = DateHelpers.nowEpochMs()
        commitTasks(tasks.map { $0.id == taskId ? copy : $0 })
    }

    func addStep(taskId: String, title: String) {
        let clean = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty, var copy = tasks.first(where: { $0.id == taskId }), copy.steps.count < 20 else { return }
        copy.steps.append(TaskStep(title: String(clean.prefix(140))))
        copy.updatedAt = DateHelpers.nowEpochMs()
        commitTasks(tasks.map { $0.id == taskId ? copy : $0 })
    }

    func skipNextUp() {
        guard let current = nextUpTask else { return }
        skips[current.id, default: 0] += 1
        UserDefaults.standard.set(today, forKey: "skipDay")
        UserDefaults.standard.set(skips, forKey: "skipCounts")
        skippedNextUpIds.insert(current.id)
        if nextUpContext.recommend(suggestionPool, excluding: skippedNextUpIds) == nil {
            skippedNextUpIds = [current.id]
        }
    }

    func focusFromKeyboard(_ task: DaylineTask) {
        guard !task.isCompleted else { return }
        if focusSession?.taskId == task.id { toggleFocusTimer() }
        else { startFocus(for: task) }
    }

    func undo() {
        guard let previous = undoStack.popLast() else { return }
        commitTasks(previous, recordUndo: false, toast: "Undid last change")
    }

    // MARK: - Focus Session

    func startFocus(for task: DaylineTask, minutes: Int? = nil) {
        let mins = minutes ?? task.minutes.flatMap { [5, 10, 15, 25].contains($0) ? $0 : nil } ?? focusMinutes
        let duration = mins * 60
        focusSession = FocusSession(
            taskId: task.id,
            durationSeconds: duration,
            remainingSeconds: duration,
            endAt: Date().addingTimeInterval(TimeInterval(duration))
        )
        isFocusSheetOpen = true
        timerTick = Date()
        scheduleFocusNotification(title: task.title, seconds: duration)
        onMenuBarNeedsRefresh?()
    }

    func toggleFocusTimer() {
        guard var session = focusSession else { return }
        if session.isRunning {
            let rem = session.currentRemaining()
            session.remainingSeconds = rem
            session.endAt = nil
            cancelFocusNotification()
        } else {
            let rem = max(1, session.remainingSeconds)
            session.endAt = Date().addingTimeInterval(TimeInterval(rem))
            if let task = focusedTask {
                scheduleFocusNotification(title: task.title, seconds: rem)
            }
        }
        focusSession = session
        timerTick = Date()
        onMenuBarNeedsRefresh?()
    }

    func extendFocus(minutes: Int = 5) {
        guard var session = focusSession else { return }
        let add = minutes * 60
        let rem = session.currentRemaining() + add
        session.durationSeconds = max(session.durationSeconds + add, rem)
        session.remainingSeconds = rem
        if session.isRunning {
            session.endAt = Date().addingTimeInterval(TimeInterval(rem))
            if let task = focusedTask {
                scheduleFocusNotification(title: task.title, seconds: rem)
            }
        }
        focusSession = session
        timerTick = Date()
        onMenuBarNeedsRefresh?()
    }

    func resetFocus(minutes: Int? = nil) {
        guard var session = focusSession else { return }
        let dur = (minutes.map { $0 * 60 }) ?? session.durationSeconds
        session.durationSeconds = dur
        session.remainingSeconds = dur
        session.endAt = Date().addingTimeInterval(TimeInterval(dur))
        focusSession = session
        timerTick = Date()
        if let task = focusedTask {
            scheduleFocusNotification(title: task.title, seconds: dur)
        }
        onMenuBarNeedsRefresh?()
    }

    func stopFocusSession() {
        focusSession = nil
        isFocusSheetOpen = false
        cancelFocusNotification()
        onMenuBarNeedsRefresh?()
    }

    private func scheduleFocusNotification(title: String, seconds: Int) {
        guard Bundle.main.bundleIdentifier != nil else { return }
        let safeSeconds = max(1, seconds)
        Task {
            let center = UNUserNotificationCenter.current()
            let granted = (try? await center.requestAuthorization(options: [.alert, .sound])) ?? false
            guard granted else { return }
            center.removePendingNotificationRequests(withIdentifiers: ["dayline.focus.done"])
            let content = UNMutableNotificationContent()
            content.title = "Focus session complete"
            content.body = title
            content.sound = .default
            let trigger = UNTimeIntervalNotificationTrigger(timeInterval: TimeInterval(safeSeconds), repeats: false)
            try? await center.add(UNNotificationRequest(identifier: "dayline.focus.done", content: content, trigger: trigger))
        }
    }

    private func cancelFocusNotification() {
        guard Bundle.main.bundleIdentifier != nil else { return }
        UNUserNotificationCenter.current().removePendingNotificationRequests(withIdentifiers: ["dayline.focus.done"])
    }

    // MARK: - Settings & Backup

    func updateServerURL(_ raw: String) {
        let normalized = ServerConfigLoader.normalizeBaseURL(raw)
        if serverURL != normalized {
            setCaptureAvailability(CaptureAvailability())
            for provider in VoiceCaptureProvider.allCases { speech.retryCloud(provider) }
        }
        serverURL = normalized
        ServerConfigLoader.saveServerURL(normalized)
        if normalized.isEmpty {
            syncStatus = .local
        } else {
            syncStatus = .connecting
            scheduleSync(delay: 0.1)
            refreshRemoteMetadata()
        }
    }

    func setEnergy(_ mode: EnergyMode) {
        energy = mode
        persist()
    }

    func setFocusMinutes(_ mins: Int) {
        focusMinutes = mins
        persist()
    }

    func setVoiceProvider(_ provider: VoiceCaptureProvider) {
        voiceProvider = provider
        if provider.usesCloudAudio { refreshCaptureAvailability() }
        persist()
    }

    func setGlobalHotkeyEnabled(_ enabled: Bool) {
        globalHotkeyEnabled = enabled
        persist()
        onHotkeyPreferenceChanged?(enabled)
    }

    func exportBackupJSON() -> Data? {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        return try? encoder.encode(DaylineBackup(tasks: tasks))
    }

    func importBackupJSON(_ data: Data) -> String? {
        do {
            let decoded = try JSONDecoder().decode(DaylineBackup.self, from: data)
            guard decoded.format == "dayline", decoded.version == 1 else {
                return "Not a valid Dayline backup file."
            }
            commitTasks(decoded.tasks, toast: "Imported \(decoded.tasks.count) tasks")
            return nil
        } catch {
            return "Could not read backup: \(error.localizedDescription)"
        }
    }

    // MARK: - Sync & Google Calendar

    func syncNow() {
        scheduleSync(delay: 0)
        refreshRemoteMetadata()
    }

    func triggerGCalSync() {
        guard !serverURL.isEmpty, !isGCalSyncing else { return }
        isGCalSyncing = true
        gcalError = ""
        Task {
            defer { isGCalSyncing = false }
            await performSyncPass()
            do {
                let api = DaylineAPIClient(baseURL: serverURL)
                let result = try await api.triggerGCalSync()
                if let status = result.status { gcalStatus = status }
                showToast("Google Calendar: \(result.summary)")
            } catch {
                gcalError = error.localizedDescription
                showToast(gcalError)
            }
        }
    }

    func setCaptureAvailability(_ status: CaptureAvailability) {
        availabilityRevision += 1
        captureAvailability = status
    }

    func refreshCaptureAvailability() {
        guard !serverURL.isEmpty else { return }
        let target = serverURL
        let revision = availabilityRevision
        Task {
            guard let status = try? await DaylineAPIClient(baseURL: target).fetchDictationAvailability(),
                  revision == availabilityRevision, target == serverURL else { return }
            setCaptureAvailability(status)
        }
    }

    func refreshRemoteMetadata() {
        refreshCaptureAvailability()
        guard !serverURL.isEmpty else { return }
        let url = serverURL
        Task {
            let api = DaylineAPIClient(baseURL: url)
            if let status = try? await api.fetchGCalStatus(), url == serverURL {
                gcalStatus = status
                if status.lastError.isEmpty { gcalError = "" }
            }
        }
    }

    func scheduleSync(delay: TimeInterval = 0.25) {
        guard !serverURL.isEmpty else {
            syncStatus = .local
            return
        }
        syncTimer?.invalidate()
        syncTimer = Timer.scheduledTimer(withTimeInterval: max(0.05, delay), repeats: false) { [weak self] _ in
            Task { @MainActor [weak self] in
                await self?.performSyncPass()
            }
        }
    }

    private func performSyncPass() async {
        guard !serverURL.isEmpty else {
            syncStatus = .local
            return
        }
        guard isOnline else {
            syncStatus = .offline
            return
        }
        guard !syncInFlight else { return }

        syncInFlight = true
        defer { syncInFlight = false }

        let (mutations, body) = SyncEngine.makeRequest(sync: syncState)
        let api = DaylineAPIClient(baseURL: serverURL)
        do {
            let resp = try await api.syncTasks(body: body)
            if let owner = syncState.owner, owner != resp.owner {
                syncStatus = .account
                return
            }
            let applied = SyncEngine.applySyncResponse(
                currentTasks: tasks,
                currentSync: syncState,
                sent: mutations,
                response: resp
            )
            if applied.changed {
                tasks = applied.tasks
                syncState = applied.sync
                persist()
                onMenuBarNeedsRefresh?()
            }
            syncRetrySeconds = 2.0
            let hasMore = resp.more || !syncState.pending.isEmpty
            syncStatus = hasMore ? .connecting : .synced
            scheduleSync(delay: hasMore ? 0.15 : 12.0)
        } catch DaylineAPIError.unauthorized {
            syncStatus = .account
        } catch DaylineAPIError.notFound {
            syncStatus = .local
            scheduleSync(delay: 60.0)
        } catch {
            syncStatus = isOnline ? .retry : .offline
            let wait = syncRetrySeconds
            syncRetrySeconds = min(60.0, syncRetrySeconds * 2.0)
            scheduleSync(delay: wait)
        }
    }

    // MARK: - Persistence & Timers

    func persist() {
        let snapshot = WorkspaceSnapshot(
            version: 1,
            tasks: tasks,
            energy: energy,
            focusMinutes: focusMinutes,
            voiceProvider: voiceProvider,
            globalHotkeyEnabled: globalHotkeyEnabled,
            sync: syncState
        )
        LocalWorkspaceStore.save(snapshot)
    }

    func showToast(_ message: String) {
        toastMessage = message
        toastClearTask?.cancel()
        toastClearTask = Task {
            try? await Task.sleep(for: .seconds(3.5))
            if !Task.isCancelled {
                toastMessage = ""
            }
        }
    }

    private func startNetworkMonitor() {
        pathMonitor.pathUpdateHandler = { [weak self] path in
            let online = path.status == .satisfied
            Task { @MainActor [weak self] in
                guard let self else { return }
                let wasOffline = !self.isOnline
                self.isOnline = online
                if !online {
                    self.syncStatus = .offline
                } else if wasOffline && !self.serverURL.isEmpty {
                    self.scheduleSync(delay: 0.2)
                    self.refreshRemoteMetadata()
                }
            }
        }
        pathMonitor.start(queue: monitorQueue)
    }

    private func startTimers() {
        focusTimer = Timer.scheduledTimer(withTimeInterval: 1.0, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self, let session = self.focusSession, session.isRunning else { return }
                self.timerTick = Date()
                let rem = session.currentRemaining(now: self.timerTick)
                if rem <= 0 {
                    var doneSession = session
                    doneSession.remainingSeconds = 0
                    doneSession.endAt = nil
                    self.focusSession = doneSession
                    NSSound.beep()
                    self.showToast("Focus session complete!")
                }
                self.onMenuBarNeedsRefresh?()
            }
        }

        dayRolloverTimer = Timer.scheduledTimer(withTimeInterval: 30.0, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self else { return }
                self.refreshSchedule()
                let nowDay = DateHelpers.localDate()
                if nowDay != self.today {
                    self.today = nowDay
                    self.skips.removeAll()
                    self.skippedNextUpIds.removeAll()
                    self.selectedCalendarDate = nowDay
                    self.calendarMonth = String(nowDay.prefix(7))
                    self.onMenuBarNeedsRefresh?()
                }
            }
        }
    }
}


// EventKit requires full access for reads. Only local time intervals leave this actor.
private actor CalendarAvailability {
    private let calendar = EKEventStore()

    func load(requestAccess: Bool) async -> [DateInterval]? {
        if requestAccess && EKEventStore.authorizationStatus(for: .event) == .notDetermined {
            guard (try? await calendar.requestFullAccessToEvents()) == true else { return nil }
        }
        guard EKEventStore.authorizationStatus(for: .event) == .fullAccess else { return nil }
        let now = Date()
        let query = calendar.predicateForEvents(withStart: now, end: now.addingTimeInterval(4 * 3600), calendars: nil)
        return calendar.events(matching: query).compactMap { event in
            guard !event.isAllDay, event.status != .canceled, event.availability != .free,
                  event.endDate > event.startDate,
                  event.notes?.hasSuffix("Synced by Dayline") != true,
                  event.attendees?.contains(where: { $0.isCurrentUser && $0.participantStatus == .declined }) != true
            else { return nil }
            return DateInterval(start: event.startDate, end: event.endDate)
        }
    }
}
