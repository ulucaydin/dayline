import DaylineCore
import SwiftUI
import UniformTypeIdentifiers

struct TaskDrag: Codable, Transferable {
    let id: String
    // No task text or notes on the pasteboard.
    let session: UUID
    static var transferRepresentation: some TransferRepresentation {
        CodableRepresentation(contentType: UTType(exportedAs: "com.dayline.macos.task", conformingTo: .data))
            .visibility(.ownProcess)
    }
}

struct TaskRowView: View {
    let task: DaylineTask
    @Bindable var store: DaylineStore
    var showPlanToday: Bool = false
    @StateObject private var hovered = StateBox(false)
    @StateObject private var showDate = StateBox(false)
    @StateObject private var showPriority = StateBox(false)
    @FocusState private var focused: Bool

    private var active: Bool { hovered.value || focused || showDate.value || showPriority.value }
    private var overdue: Bool { !task.isCompleted && !task.due.isEmpty && task.due < store.today }

    private func edit() {
        store.selectedTaskID = task.id
        store.editingTask = task
    }

    var body: some View {
        HStack(spacing: 10) {
            Button { withAnimation(.spring(duration: 0.2)) { store.toggleComplete(task.id) } } label: {
                Image(systemName: task.isCompleted ? "checkmark.circle.fill" : "circle")
                    .font(.system(size: 20))
                    .foregroundStyle(task.isCompleted ? DaylineTheme.green : DaylineTheme.lineStrong)
                    .frame(width: 26, height: 30)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(task.isCompleted ? "Mark incomplete" : "Mark done")
            .help(task.isCompleted ? "Mark incomplete" : "Mark done")

            VStack(alignment: .leading, spacing: 5) {
                Text(task.title)
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(task.isCompleted ? DaylineTheme.muted : DaylineTheme.ink)
                    .strikethrough(task.isCompleted)
                    .lineLimit(2)
                    .allowsHitTesting(false)
                HStack(spacing: 5) {
                    TagPill(text: task.space.label, dotColor: DaylineTheme.spaceForeground(task.space),
                            foreground: DaylineTheme.spaceForeground(task.space),
                            background: DaylineTheme.spaceBackground(task.space))
                        .allowsHitTesting(false)
                    if !task.due.isEmpty || !task.plan.isEmpty || active { dateButton }
                    if task.priority != .normal || active { priorityMenu }
                    if let mins = task.minutes {
                        Label("\(mins)m", systemImage: "clock").allowsHitTesting(false)
                    }
                    if !task.steps.isEmpty {
                        Label("\(task.completedStepsCount)/\(task.steps.count)", systemImage: "checklist")
                            .allowsHitTesting(false)
                    }
                }
                .lineLimit(1)
                .font(.system(size: 11.5, weight: .medium))
                .foregroundStyle(DaylineTheme.muted)
            }
            Spacer(minLength: 0)
            if active {
                HStack(spacing: 4) {
                    if showPlanToday && !task.isCompleted {
                        Button("Today") { store.planForToday(task.id) }
                            .buttonStyle(SecondaryActionButtonStyle(compact: true))
                    }
                    if !task.isCompleted {
                        Button { store.focusFromKeyboard(task) } label: {
                            Image(systemName: store.focusSession?.taskId == task.id && store.focusSession?.isRunning == true
                                  ? "pause.fill" : "play.fill")
                                .font(.system(size: 11))
                                .frame(width: 28, height: 28)
                                .background(DaylineTheme.greenSoft, in: RoundedRectangle(cornerRadius: 7))
                        }
                        .buttonStyle(.plain)
                        .help("Start or pause focus (Space)")
                    }
                    Menu { actions } label: {
                        Image(systemName: "ellipsis").frame(width: 24, height: 28)
                    }
                    .menuStyle(.borderlessButton)
                    .menuIndicator(.hidden)
                    .frame(width: 24)
                    .accessibilityLabel("More actions")
                }
                .foregroundStyle(DaylineTheme.mutedStrong)
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 11)
        .frame(maxWidth: .infinity, minHeight: 66, alignment: .leading)
        .background {
            // A sibling behind the controls keeps every gap clickable without stealing their clicks.
            Button(action: edit) {
                Rectangle().fill(active ? DaylineTheme.canvas : DaylineTheme.surface)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Edit \(task.title)")
        }
        .focusable()
        .focused($focused)
        .onChange(of: focused) { _, value in if value { store.selectedTaskID = task.id } }
        .onKeyPress(.return) { edit(); return .handled }
        .onKeyPress(.space, phases: .down) { _ in
            guard !task.isCompleted else { return .ignored }
            store.focusFromKeyboard(task)
            return .handled
        }
        .onHover { over in
            hovered.value = over
            if over { store.selectedTaskID = task.id }
            else if !focused && store.selectedTaskID == task.id { store.selectedTaskID = nil }
        }
        .contextMenu { actions }
        .draggable(TaskDrag(id: task.id, session: store.dragSession)) {
            Text(task.title).lineLimit(1).padding(10).background(.regularMaterial, in: RoundedRectangle(cornerRadius: 9))
        }
    }

    private var dateButton: some View {
        Button { showDate.value = true } label: {
            HStack(spacing: 4) {
                if task.due.isEmpty || (!task.plan.isEmpty && task.plan != task.due) {
                    TagPill(text: task.plan.isEmpty ? "Plan" : DateHelpers.dateText(task.plan, today: store.today),
                            icon: "calendar", foreground: DaylineTheme.mutedStrong, background: DaylineTheme.greenSoft)
                }
                if !task.due.isEmpty {
                    let time = task.dueTime.isEmpty ? "" : " · \(DateHelpers.dueTimeText(task.dueTime, compact: true))"
                    TagPill(text: "Due \(DateHelpers.dateText(task.due, today: store.today))\(time)",
                            foreground: overdue ? DaylineTheme.overdue : DaylineTheme.mutedStrong,
                            background: overdue ? DaylineTheme.overdueSoft : DaylineTheme.canvas)
                }
            }.contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help("Change plan or deadline")
        .popover(isPresented: $showDate.value) {
            SchedulePicker(store: store, task: task)
        }
    }

    private var priorityMenu: some View {
        Button { showPriority.value = true } label: {
            TagPill(text: task.priority.label, icon: "flag.fill",
                    foreground: task.priority == .high ? DaylineTheme.warm : DaylineTheme.mutedStrong,
                    background: task.priority == .high ? DaylineTheme.warmSoft : DaylineTheme.greenSoft)
        }
        .buttonStyle(.plain)
        .fixedSize()
        .help("Change priority")
        .popover(isPresented: $showPriority.value) {
            VStack(alignment: .leading, spacing: 4) {
                ForEach(TaskPriority.allCases.reversed()) { level in
                    Button {
                        showPriority.value = false
                        store.setPriority(task.id, level)
                    } label: {
                        HStack {
                            Text(level.label)
                            Spacer()
                            if task.priority == level { Image(systemName: "checkmark") }
                        }
                        .padding(7)
                        .frame(width: 112)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(6)
            .onExitCommand { showPriority.value = false }
        }
    }

    @ViewBuilder private var actions: some View {
        Button("Edit task", action: edit)
        if !task.isCompleted {
            Button("Start focus") { store.startFocus(for: task) }
            Button("Plan for tomorrow") { store.deferToTomorrow(task.id) }
            if task.plan != store.today { Button("Plan for today") { store.planForToday(task.id) } }
        }
        Button(task.isCompleted ? "Reopen" : "Mark done") { store.toggleComplete(task.id) }
        Divider()
        Button("Delete", role: .destructive) { store.deleteTask(task.id) }
    }
}

private struct SchedulePicker: View {
    @Bindable var store: DaylineStore
    let task: DaylineTask
    @Environment(\.dismiss) private var dismiss
    @StateObject private var deadline = StateBox(false)

    var body: some View {
        let iso = deadline.value ? task.due : task.plan
        VStack(spacing: 10) {
            Picker("Change", selection: $deadline.value) {
                Text("Plan").tag(false)
                Text("Deadline").tag(true)
            }.labelsHidden().pickerStyle(.segmented)
            Text(deadline.value ? "Changes the actual due date" : "Keeps your deadline unchanged")
                .font(.caption).foregroundStyle(.secondary)
            DatePicker("Date", selection: Binding(get: {
                guard let d = DateHelpers.dateComponents(from: iso) else { return Date() }
                return DateHelpers.gregorianCalendar().date(from: DateComponents(year: d.year, month: d.month, day: d.day, hour: 12)) ?? Date()
            }, set: { apply(DateHelpers.localDate($0)) }), displayedComponents: .date)
                .datePickerStyle(.graphical).labelsHidden()
            HStack {
                Button("Today") { apply(store.today) }
                Button("Tomorrow") { apply(DateHelpers.daysFrom(store.today, offset: 1)) }
                Button("Clear") { apply("") }.disabled(iso.isEmpty)
            }
        }
        .frame(width: 260)
        .padding()
        .onExitCommand { dismiss() }
    }

    private func apply(_ iso: String) {
        dismiss()
        if deadline.value {
            guard var copy = store.tasks.first(where: { $0.id == task.id }) else { return }
            copy.due = iso
            if iso.isEmpty { copy.dueTime = "" }
            store.updateTask(copy, toast: iso.isEmpty ? "Deadline cleared" : "Deadline updated")
        } else {
            store.reschedule(task.id, to: iso)
        }
    }
}
