import AppKit
import DaylineCore
import Foundation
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
    var captureAvailability: CaptureAvailability = CaptureAvailability()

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

    var nextUpTask: DaylineTask? {
        if let session = focusSession, let focused = tasks.first(where: { $0.id == session.taskId && !$0.isCompleted }) {
            return focused
        }
        let pool = todayOpenTasks.isEmpty
            ? SmartRanker.orderTasks(openTasks, today: today, energy: energy, sort: .smart)
            : SmartRanker.orderTasks(todayOpenTasks, today: today, energy: energy, sort: .smart)
        if let candidate = pool.first(where: { !skippedNextUpIds.contains($0.id) }) {
            return candidate
        }
        return pool.first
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

    func planForToday(_ taskId: String) {
        guard var copy = tasks.first(where: { $0.id == taskId }) else { return }
        copy.plan = today
        copy.updatedAt = DateHelpers.nowEpochMs()
        commitTasks(tasks.map { $0.id == taskId ? copy : $0 }, toast: "Moved to Today")
    }

    func deferToTomorrow(_ taskId: String) {
        guard var copy = tasks.first(where: { $0.id == taskId }) else { return }
        let tmrw = DateHelpers.daysFrom(today, offset: 1)
        copy.plan = tmrw
        if !copy.due.isEmpty && copy.due <= today {
            copy.due = tmrw
        }
        copy.updatedAt = DateHelpers.nowEpochMs()
        if focusSession?.taskId == taskId {
            stopFocusSession()
        }
        commitTasks(tasks.map { $0.id == taskId ? copy : $0 }, toast: "Moved to Tomorrow")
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
        skippedNextUpIds.insert(current.id)
        let pool = todayOpenTasks.isEmpty ? openTasks : todayOpenTasks
        if pool.allSatisfy({ skippedNextUpIds.contains($0.id) }) {
            skippedNextUpIds.removeAll()
        }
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

    func refreshRemoteMetadata() {
        guard !serverURL.isEmpty else { return }
        let url = serverURL
        Task {
            let api = DaylineAPIClient(baseURL: url)
            if let status = try? await api.fetchGCalStatus() {
                gcalStatus = status
                if status.lastError.isEmpty { gcalError = "" }
            }
            if let avail = try? await api.fetchDictationAvailability() {
                captureAvailability = avail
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
                let nowDay = DateHelpers.localDate()
                if nowDay != self.today {
                    self.today = nowDay
                    self.selectedCalendarDate = nowDay
                    self.calendarMonth = String(nowDay.prefix(7))
                    self.onMenuBarNeedsRefresh?()
                }
            }
        }
    }
}
