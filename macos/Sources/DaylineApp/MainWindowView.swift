import DaylineCore
import SwiftUI

private struct SidebarRowTarget: ViewModifier {
    let selected: Bool
    @StateObject private var isHovering = StateBox(false)

    func body(content: Content) -> some View {
        let background = isHovering.value ? DaylineTheme.canvas : Color.clear
        content
            .padding(.horizontal, 10)
            .padding(.vertical, 7)
            .frame(maxWidth: .infinity, minHeight: 34, alignment: .leading)
            .background(selected ? DaylineTheme.greenSoft : background, in: RoundedRectangle(cornerRadius: 9, style: .continuous))
            .contentShape(Rectangle())
            .onHover { isHovering.value = $0 }
    }
}

struct MainWindowView: View {
    @Bindable var store: DaylineStore
    var openSettings: () -> Void
    var openQuickCapture: () -> Void

    @StateObject private var showNextSevenDays = StateBox(false)
    @StateObject private var showCompletedToday = StateBox(false)

    var body: some View {
        NavigationSplitView {
            sidebar
                .navigationSplitViewColumnWidth(min: 205, ideal: 222, max: 250)
        } detail: {
            ZStack(alignment: .bottom) {
                DaylineTheme.canvas.ignoresSafeArea()

                ScrollView {
                    VStack(alignment: .leading, spacing: 18) {
                        headerBar

                        switch store.activeView {
                        case .today:
                            todayWorkspace
                        case .calendar:
                            CalendarWorkspaceView(store: store)
                        default:
                            collectionWorkspace(view: store.activeView)
                        }
                    }
                    .frame(maxWidth: 820, alignment: .leading)
                    .padding(.horizontal, 28)
                    .padding(.vertical, 22)
                    .frame(maxWidth: .infinity)
                }

                if !store.toastMessage.isEmpty {
                    toastBanner
                        .padding(.bottom, 18)
                        .transition(.move(edge: .bottom).combined(with: .opacity))
                }
            }
        }
        .sheet(item: $store.editingTask) { task in
            TaskEditorSheet(task: task, store: store)
                .onExitCommand { store.editingTask = nil }
        }
        .sheet(isPresented: $store.isFocusSheetOpen) {
            FocusView(store: store)
                .onExitCommand { store.isFocusSheetOpen = false }
        }
        .sheet(isPresented: $store.isSearchOpen) {
            SearchOverlayView(store: store)
                .onExitCommand { store.isSearchOpen = false }
        }
        .preferredColorScheme(.light)
        .onChange(of: store.activeView) { _, _ in store.selectedTaskID = nil }
        .animation(.easeInOut(duration: 0.18), value: store.toastMessage)
    }

    // MARK: - Sidebar

    private var sidebar: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 10) {
                ZStack {
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .fill(DaylineTheme.green)
                        .frame(width: 28, height: 28)
                    Image(systemName: "sunrise.fill")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(.white)
                }
                Text("dayline.")
                    .font(.system(size: 18, weight: .bold))
                    .foregroundStyle(DaylineTheme.ink)
                Spacer()
            }
            .padding(.horizontal, 12)
            .padding(.top, 10)

            Button(action: openQuickCapture) {
                HStack {
                    Label("Speak", systemImage: "mic.fill")
                    Spacer()
                    Text("⌥Space")
                        .font(.system(size: 11, weight: .semibold, design: .monospaced))
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(.white.opacity(0.18), in: RoundedRectangle(cornerRadius: 5))
                }
                .frame(maxWidth: .infinity)
                .contentShape(Rectangle())
            }
            .buttonStyle(PrimaryActionButtonStyle())
            .padding(.horizontal, 10)

            VStack(spacing: 2) {
                ForEach([SidebarView.today, .inbox, .calendar, .upcoming, .completed]) { item in
                    if item == .calendar {
                        sidebarRow(item)
                            .dropDestination(for: TaskDrag.self) { _, _ in false } isTargeted: { over in
                                if over { store.activeView = .calendar }
                            }
                    } else {
                        sidebarRow(item)
                    }
                }
            }
            .padding(.horizontal, 8)

            Divider().padding(.horizontal, 12)

            VStack(alignment: .leading, spacing: 2) {
                Text("SPACES")
                    .font(.system(size: 10.5, weight: .bold))
                    .foregroundStyle(DaylineTheme.muted)
                    .padding(.horizontal, 10)
                    .padding(.bottom, 4)
                sidebarRow(.work, tint: DaylineTheme.workAccent)
                sidebarRow(.personal, tint: DaylineTheme.personalAccent)
            }
            .padding(.horizontal, 8)

            Spacer()

            VStack(alignment: .leading, spacing: 6) {
                Button(action: { store.syncNow() }) {
                    HStack(spacing: 7) {
                        Circle()
                            .fill(syncDotColor)
                            .frame(width: 7, height: 7)
                        Text(syncShortLabel)
                            .font(.system(size: 11.5, weight: .medium))
                            .foregroundStyle(DaylineTheme.muted)
                            .lineLimit(1)
                        Spacer()
                        Image(systemName: "arrow.clockwise")
                            .font(.system(size: 10.5, weight: .semibold))
                            .foregroundStyle(DaylineTheme.muted)
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
                    .background(DaylineTheme.canvas, in: RoundedRectangle(cornerRadius: 8))
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help(store.syncStatus.message)

                Button(action: openSettings) {
                    Label("Settings", systemImage: "gearshape")
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(DaylineTheme.mutedStrong)
                        .modifier(SidebarRowTarget(selected: false))
                }
                .buttonStyle(.plain)
            }
            .padding(.horizontal, 8)
            .padding(.bottom, 12)
        }
        .background(DaylineTheme.surface)
    }

    private func sidebarRow(_ item: SidebarView, tint: Color? = nil) -> some View {
        let selected = store.activeView == item
        return Button(action: { store.activeView = item }) {
            HStack(spacing: 9) {
                Image(systemName: item.icon)
                    .font(.system(size: 13.5, weight: .medium))
                    .foregroundStyle(selected ? DaylineTheme.green : (tint ?? DaylineTheme.mutedStrong))
                    .frame(width: 18)
                    .accessibilityHidden(true)
                Text(item.label)
                    .font(.system(size: 13.5, weight: selected ? .semibold : .medium))
                    .foregroundStyle(selected ? DaylineTheme.green : DaylineTheme.ink)
                Spacer()
                if item == .inbox && store.inboxCount > 0 {
                    Text("\(store.inboxCount)")
                        .font(.system(size: 11, weight: .bold))
                        .foregroundStyle(DaylineTheme.mutedStrong)
                        .padding(.horizontal, 7)
                        .padding(.vertical, 2)
                        .background(DaylineTheme.canvas, in: Capsule())
                }
            }
            .modifier(SidebarRowTarget(selected: selected))
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    private var syncDotColor: Color {
        switch store.syncStatus {
        case .synced: return DaylineTheme.green
        case .connecting: return DaylineTheme.warm
        case .offline, .retry, .account: return DaylineTheme.overdue
        case .local: return DaylineTheme.muted
        }
    }

    private var syncShortLabel: String {
        switch store.syncStatus {
        case .synced: return "Synced"
        case .connecting: return "Syncing…"
        case .offline: return "Offline"
        case .retry: return "Retrying…"
        case .account: return "Account mismatch"
        case .local: return "Local only"
        }
    }

    // MARK: - Header Bar

    private var headerBar: some View {
        HStack(alignment: .top) {
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 5) {
                    Image(systemName: store.activeView == .today ? "sunrise" : store.activeView.icon)
                        .font(.system(size: 11, weight: .bold))
                    Text(store.activeView == .today ? DateHelpers.shortHeaderDate(store.today) : "WORKSPACE")
                        .font(.system(size: 11, weight: .bold))
                        .tracking(0.6)
                }
                .foregroundStyle(DaylineTheme.green)

                Text(store.activeView.label)
                    .font(.system(size: 28, weight: .bold))
                    .foregroundStyle(DaylineTheme.ink)

                if !store.activeView.description.isEmpty {
                    Text(store.activeView.description)
                        .font(.system(size: 13.5))
                        .foregroundStyle(DaylineTheme.muted)
                }
            }

            Spacer()

            HStack(spacing: 10) {
                if let session = store.focusSession {
                    Button(action: { store.isFocusSheetOpen = true }) {
                        HStack(spacing: 6) {
                            Image(systemName: "timer")
                            Text("Focus · \(DateHelpers.formatCountdown(session.currentRemaining(now: store.timerTick)))")
                                .monospacedDigit()
                        }
                        .font(.system(size: 12.5, weight: .semibold))
                        .foregroundStyle(DaylineTheme.green)
                        .padding(.horizontal, 11)
                        .padding(.vertical, 6)
                        .background(DaylineTheme.greenSoft, in: RoundedRectangle(cornerRadius: 9))
                        .overlay(RoundedRectangle(cornerRadius: 9).stroke(DaylineTheme.lineStrong, lineWidth: 1))
                    }
                    .buttonStyle(.plain)
                }

                Button(action: { store.isSearchOpen = true }) {
                    HStack(spacing: 7) {
                        Image(systemName: "magnifyingglass")
                            .foregroundStyle(DaylineTheme.muted)
                        Text("Search tasks")
                            .foregroundStyle(DaylineTheme.muted)
                        Spacer(minLength: 12)
                        Text("⌘K")
                            .font(.system(size: 11, weight: .semibold, design: .monospaced))
                            .foregroundStyle(DaylineTheme.muted)
                            .padding(.horizontal, 5)
                            .padding(.vertical, 2)
                            .background(DaylineTheme.canvas, in: RoundedRectangle(cornerRadius: 4))
                    }
                    .font(.system(size: 13))
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
                    .frame(width: 190)
                    .background(DaylineTheme.surface, in: RoundedRectangle(cornerRadius: 9))
                    .overlay(RoundedRectangle(cornerRadius: 9).stroke(DaylineTheme.lineStrong, lineWidth: 1))
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
        }
    }

    // MARK: - Today View

    private var todayWorkspace: some View {
        let doneCount = store.completedTodayTasks.count
        let openCount = store.todayOpenTasks.count
        let total = doneCount + openCount
        let progress = total > 0 ? Double(doneCount) / Double(total) : 0
        let remainingLabel = DateHelpers.formatDuration(store.totalMinutesRemainingToday)

        return VStack(alignment: .leading, spacing: 16) {
            // Today pulse strip
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Text(total > 0 ? "\(doneCount) of \(total) done" : "Clear runway today")
                        .font(.system(size: 13, weight: .bold))
                        .foregroundStyle(DaylineTheme.ink)
                    Spacer()
                    Text(openCount > 0
                         ? "\(openCount) left\(remainingLabel.isEmpty ? "" : " · ~\(remainingLabel)")"
                         : "All caught up")
                        .font(.system(size: 12.5, weight: .medium))
                        .foregroundStyle(DaylineTheme.muted)
                }
                GeometryReader { geo in
                    ZStack(alignment: .leading) {
                        Capsule().fill(DaylineTheme.canvas)
                        Capsule()
                            .fill(DaylineTheme.green)
                            .frame(width: max(progress > 0 ? 10 : 0, geo.size.width * progress))
                    }
                }
                .frame(height: 6)
            }
            .padding(14)
            .background(DaylineTheme.surface, in: RoundedRectangle(cornerRadius: 13, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 13, style: .continuous).stroke(DaylineTheme.line, lineWidth: 1))

            // Unified quick capture
            QuickCaptureBar(store: store, defaultSpace: store.todaySpaceFilter ?? .inbox, defaultPlan: store.today)

            // Next Up Hero Card
            if let nextUp = store.nextUpTask {
                nextUpCard(nextUp)
            }

            // Today's list header + filters
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 8) {
                    Text("Today’s list")
                        .font(.system(size: 16, weight: .bold))
                        .foregroundStyle(DaylineTheme.ink)
                    Text("\(store.todayFilteredTasks.count)")
                        .font(.system(size: 11.5, weight: .bold))
                        .foregroundStyle(DaylineTheme.mutedStrong)
                        .padding(.horizontal, 7)
                        .padding(.vertical, 2)
                        .background(DaylineTheme.line, in: Capsule())
                    Spacer()
                }

                HStack(spacing: 8) {
                    filterChip("All", selected: store.todaySpaceFilter == nil) { store.todaySpaceFilter = nil }
                    filterChip("Work", dot: DaylineTheme.workAccent, selected: store.todaySpaceFilter == .work) { store.todaySpaceFilter = .work }
                    filterChip("Personal", dot: DaylineTheme.personalAccent, selected: store.todaySpaceFilter == .personal) { store.todaySpaceFilter = .personal }

                    Spacer()

                    Button(action: { store.setEnergy(store.energy == .light ? .any : .light) }) {
                        Label("Light", systemImage: "leaf")
                            .font(.system(size: 12.5, weight: .semibold))
                            .foregroundStyle(store.energy == .light ? DaylineTheme.green : DaylineTheme.mutedStrong)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 5)
                            .background(store.energy == .light ? DaylineTheme.greenSoft : DaylineTheme.surface, in: RoundedRectangle(cornerRadius: 8))
                            .overlay(RoundedRectangle(cornerRadius: 8).stroke(store.energy == .light ? DaylineTheme.green : DaylineTheme.lineStrong, lineWidth: 1))
                    }
                    .buttonStyle(.plain)
                    .help("Boost quick ≤15m wins when energy is low")

                    Picker("", selection: $store.sort) {
                        ForEach(SortMode.allCases) { mode in
                            Text(mode.label).tag(mode)
                        }
                    }
                    .labelsHidden()
                    .frame(width: 132)
                }

                taskCardPanel(store.todayFilteredTasks, emptyTitle: "Nothing scheduled for Today", emptySubtitle: "Capture a task above or triage something from Inbox.")
            }

            if !store.upcomingSevenDays.isEmpty {
                DisclosureGroup(isExpanded: $showNextSevenDays.value) {
                    taskCardPanel(store.upcomingSevenDays)
                        .padding(.top, 8)
                } label: {
                    HStack(spacing: 6) {
                        Text("Next 7 days")
                            .font(.system(size: 13.5, weight: .semibold))
                            .foregroundStyle(DaylineTheme.mutedStrong)
                        Text("\(store.upcomingSevenDays.count)")
                            .font(.system(size: 11, weight: .bold))
                            .foregroundStyle(DaylineTheme.muted)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 1)
                            .background(DaylineTheme.line, in: Capsule())
                    }
                }
            }

            if !store.completedTodayTasks.isEmpty {
                DisclosureGroup(isExpanded: $showCompletedToday.value) {
                    taskCardPanel(store.completedTodayTasks)
                        .padding(.top, 8)
                } label: {
                    HStack(spacing: 6) {
                        Text("Completed today")
                            .font(.system(size: 13.5, weight: .semibold))
                            .foregroundStyle(DaylineTheme.mutedStrong)
                        Text("\(store.completedTodayTasks.count)")
                            .font(.system(size: 11, weight: .bold))
                            .foregroundStyle(DaylineTheme.muted)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 1)
                            .background(DaylineTheme.line, in: Capsule())
                    }
                }
            }
        }
    }

    private func nextUpCard(_ task: DaylineTask) -> some View {
        let isFocused = store.focusSession?.taskId == task.id
        let reasons = store.nextUpContext.reasons(for: task)

        return VStack(alignment: .leading, spacing: 11) {
            HStack(spacing: 6) {
                Image(systemName: isFocused ? "timer" : "sparkles")
                    .font(.system(size: 10.5, weight: .bold))
                Text(isFocused ? "IN FOCUS" : "NEXT UP")
                    .font(.system(size: 10.5, weight: .bold))
                    .tracking(0.7)
            }
            .foregroundStyle(DaylineTheme.green)
            .padding(.horizontal, 9)
            .padding(.vertical, 4)
            .background(DaylineTheme.surface.opacity(0.9), in: RoundedRectangle(cornerRadius: 7))

            Button(task.title) { store.editingTask = task }
                .buttonStyle(.plain)
                .font(.system(size: 20, weight: .bold))
                .foregroundStyle(DaylineTheme.ink)

            HStack(spacing: 10) {
                Label(task.space.label, systemImage: task.space.sfSymbol)
                if !task.dueTime.isEmpty {
                    Label(DateHelpers.dueTimeText(task.dueTime), systemImage: "clock")
                }
                if let mins = task.minutes {
                    Label("\(mins) min", systemImage: "hourglass")
                }
                if !reasons.isEmpty {
                    Text("· \(reasons.joined(separator: " · "))")
                }
            }
            .font(.system(size: 12.5, weight: .medium))
            .foregroundStyle(DaylineTheme.mutedStrong)

            if let step = task.firstUncheckedStep {
                HStack(spacing: 8) {
                    Text("FIRST STEP")
                        .font(.system(size: 10, weight: .bold))
                        .foregroundStyle(DaylineTheme.green)
                    Text(step.title)
                        .font(.system(size: 12.5, weight: .medium))
                        .foregroundStyle(DaylineTheme.ink)
                        .lineLimit(1)
                    Spacer()
                }
                .padding(.horizontal, 11)
                .padding(.vertical, 7)
                .background(DaylineTheme.surface.opacity(0.78), in: RoundedRectangle(cornerRadius: 8))
            }

            HStack(spacing: 10) {
                Button(action: {
                    if isFocused { store.isFocusSheetOpen = true } else { store.startFocus(for: task) }
                }) {
                    Label(isFocused ? "Open focus" : "Start focus", systemImage: "play.fill")
                }
                .buttonStyle(PrimaryActionButtonStyle())

                Button(action: { store.toggleComplete(task.id) }) {
                    Label("Done", systemImage: "checkmark")
                }
                .buttonStyle(SecondaryActionButtonStyle())

                Button(action: { store.skipNextUp() }) {
                    Label("Something else", systemImage: "arrow.triangle.2.circlepath")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(DaylineTheme.mutedStrong)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 6)
                }
                .buttonStyle(.plain)
                .disabled(isFocused || store.suggestionPool.count < 2)

                Spacer()
            }
        }
        .padding(18)
        .background(
            LinearGradient(
                colors: [DaylineTheme.greenSoft, DaylineTheme.heroTint],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            ),
            in: RoundedRectangle(cornerRadius: 16, style: .continuous)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .stroke(DaylineTheme.lineStrong.opacity(0.75), lineWidth: 1)
        )
    }

    // MARK: - Collection Views

    private func collectionWorkspace(view: SidebarView) -> some View {
        let items: [DaylineTask] = {
            switch view {
            case .completed:
                return store.tasks.filter(\.isCompleted).sorted { ($0.completedAt ?? 0) > ($1.completedAt ?? 0) }
            case .upcoming:
                return store.openTasks
                    .filter { SmartRanker.nextDate($0) > store.today }
                    .sorted { SmartRanker.nextDate($0) < SmartRanker.nextDate($1) }
            case .inbox:
                return SmartRanker.orderTasks(store.openTasks.filter { $0.space == .inbox }, today: store.today, energy: store.energy, sort: store.sort)
            case .work:
                return SmartRanker.orderTasks(store.openTasks.filter { $0.space == .work }, today: store.today, energy: store.energy, sort: store.sort)
            case .personal:
                return SmartRanker.orderTasks(store.openTasks.filter { $0.space == .personal }, today: store.today, energy: store.energy, sort: store.sort)
            default:
                return []
            }
        }()

        let defaultSpace: TaskSpace = view == .work ? .work : (view == .personal ? .personal : .inbox)

        return VStack(alignment: .leading, spacing: 16) {
            if view != .completed {
                QuickCaptureBar(store: store, defaultSpace: defaultSpace)
            }
            HStack {
                Text(view == .completed ? "Finished" : "Tasks")
                    .font(.system(size: 16, weight: .bold))
                    .foregroundStyle(DaylineTheme.ink)
                Text("\(items.count)")
                    .font(.system(size: 11.5, weight: .bold))
                    .foregroundStyle(DaylineTheme.mutedStrong)
                    .padding(.horizontal, 7)
                    .padding(.vertical, 2)
                    .background(DaylineTheme.line, in: Capsule())
                Spacer()
                if view != .completed && view != .upcoming {
                    Picker("", selection: $store.sort) {
                        ForEach(SortMode.allCases) { mode in
                            Text(mode.label).tag(mode)
                        }
                    }
                    .labelsHidden()
                    .frame(width: 132)
                }
            }
            taskCardPanel(
                items,
                showPlanToday: view == .inbox,
                emptyTitle: view == .completed ? "No completed tasks yet" : "All clear",
                emptySubtitle: view == .inbox ? "Inbox zero! Capture anything on your mind above." : "Nothing here right now."
            )
        }
    }

    // MARK: - Helpers

    private func filterChip(_ title: String, dot: Color? = nil, selected: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 5) {
                if let dot {
                    Circle().fill(dot).frame(width: 6, height: 6)
                }
                Text(title)
                    .font(.system(size: 12.5, weight: .semibold))
            }
            .foregroundStyle(selected ? DaylineTheme.green : DaylineTheme.mutedStrong)
            .padding(.horizontal, 10)
            .padding(.vertical, 5)
            .background(selected ? DaylineTheme.greenSoft : DaylineTheme.surface, in: RoundedRectangle(cornerRadius: 8))
            .overlay(RoundedRectangle(cornerRadius: 8).stroke(selected ? DaylineTheme.green.opacity(0.4) : DaylineTheme.line, lineWidth: 1))
        }
        .buttonStyle(.plain)
    }

    private func taskCardPanel(
        _ items: [DaylineTask],
        showPlanToday: Bool = false,
        emptyTitle: String = "Clear",
        emptySubtitle: String = ""
    ) -> some View {
        VStack(spacing: 0) {
            if items.isEmpty {
                VStack(spacing: 6) {
                    Image(systemName: "checkmark.seal")
                        .font(.system(size: 24))
                        .foregroundStyle(DaylineTheme.green.opacity(0.65))
                    Text(emptyTitle)
                        .font(.system(size: 14.5, weight: .bold))
                        .foregroundStyle(DaylineTheme.ink)
                    if !emptySubtitle.isEmpty {
                        Text(emptySubtitle)
                            .font(.system(size: 12.5))
                            .foregroundStyle(DaylineTheme.muted)
                    }
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 34)
            } else {
                ForEach(Array(items.enumerated()), id: \.element.id) { idx, task in
                    TaskRowView(task: task, store: store, showPlanToday: showPlanToday)
                    if idx < items.count - 1 {
                        Divider().padding(.leading, 44)
                    }
                }
            }
        }
        .background(DaylineTheme.surface, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).stroke(DaylineTheme.line, lineWidth: 1))
        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
    }

    private var toastBanner: some View {
        HStack(spacing: 12) {
            Text(store.toastMessage)
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(.white)
            if store.canUndo {
                Button("Undo") { store.undo() }
                    .font(.system(size: 12.5, weight: .bold))
                    .foregroundStyle(DaylineTheme.heroTint)
                    .buttonStyle(.plain)
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .background(DaylineTheme.ink, in: Capsule())
        .shadow(color: .black.opacity(0.18), radius: 10, y: 4)
    }
}
