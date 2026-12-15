import Combine
import DaylineCore
import SwiftUI

@MainActor
private final class TaskEditorDraft: ObservableObject {
    @Published var title: String
    @Published var space: TaskSpace
    @Published var priority: TaskPriority
    @Published var due: String
    @Published var plan: String
    @Published var dueTime: String
    @Published var useExactClock: Bool
    @Published var clockDate: Date
    @Published var minutesText: String
    @Published var notes: String
    @Published var stepsText: String

    init(task: DaylineTask) {
        self.title = task.title
        self.space = task.space
        self.priority = task.priority
        self.due = task.due
        self.plan = task.plan
        self.dueTime = task.dueTime
        let isClock = DateHelpers.isClockTime(task.dueTime)
        self.useExactClock = isClock
        var comps = Calendar.current.dateComponents([.year, .month, .day], from: Date())
        if isClock {
            let p = task.dueTime.split(separator: ":")
            comps.hour = Int(p[0]) ?? 9
            comps.minute = Int(p[1]) ?? 0
        } else {
            comps.hour = 9
            comps.minute = 0
        }
        self.clockDate = Calendar.current.date(from: comps) ?? Date()
        self.minutesText = task.minutes.map(String.init) ?? ""
        self.notes = task.notes
        self.stepsText = task.steps.map(\.title).joined(separator: "\n")
    }
}

struct TaskEditorSheet: View {
    let task: DaylineTask
    @Bindable var store: DaylineStore
    @Environment(\.dismiss) private var dismiss
    @StateObject private var draft: TaskEditorDraft

    init(task: DaylineTask, store: DaylineStore) {
        self.task = task
        self.store = store
        _draft = StateObject(wrappedValue: TaskEditorDraft(task: task))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Text("Edit task")
                    .font(.system(size: 17, weight: .bold))
                    .foregroundStyle(DaylineTheme.ink)
                Spacer()
                Button(action: { dismiss() }) {
                    Image(systemName: "xmark")
                        .font(.system(size: 12, weight: .bold))
                        .foregroundStyle(DaylineTheme.muted)
                }
                .buttonStyle(.plain)
            }

            ScrollView {
                VStack(alignment: .leading, spacing: 13) {
                    fieldGroup("Task name") {
                        TextField("Task title", text: $draft.title)
                            .textFieldStyle(.roundedBorder)
                    }

                    HStack(spacing: 14) {
                        fieldGroup("Space") {
                            Picker("", selection: $draft.space) {
                                ForEach(TaskSpace.allCases) { sp in Text(sp.label).tag(sp) }
                            }
                            .pickerStyle(.segmented)
                            .labelsHidden()
                        }
                        fieldGroup("Priority") {
                            Picker("", selection: $draft.priority) {
                                ForEach(TaskPriority.allCases) { p in Text(p.label).tag(p) }
                            }
                            .pickerStyle(.segmented)
                            .labelsHidden()
                        }
                    }

                    HStack(spacing: 12) {
                        fieldGroup("Estimate (min)") {
                            HStack(spacing: 6) {
                                TextField("—", text: $draft.minutesText)
                                    .textFieldStyle(.roundedBorder)
                                    .frame(width: 70)
                                ForEach([5, 15, 30, 60], id: \.self) { m in
                                    Button("\(m)m") { draft.minutesText = "\(m)" }
                                        .buttonStyle(SecondaryActionButtonStyle(compact: true))
                                }
                            }
                        }
                    }

                    HStack(spacing: 14) {
                        dateField("Planned", value: $draft.plan)
                        dateField("Due", value: $draft.due)
                    }

                    fieldGroup("Time of day (exact clock time creates a timed Google Calendar block)") {
                        VStack(alignment: .leading, spacing: 8) {
                            HStack(spacing: 6) {
                                ForEach([("", "Any"), ("morning", "Morning"), ("afternoon", "Afternoon"), ("evening", "Evening"), ("eod", "EOD")], id: \.0) { val, lbl in
                                    let active = !draft.useExactClock && draft.dueTime == val
                                    Button(lbl) {
                                        draft.useExactClock = false
                                        draft.dueTime = val
                                    }
                                    .font(.system(size: 12, weight: .semibold))
                                    .foregroundStyle(active ? .white : DaylineTheme.mutedStrong)
                                    .padding(.horizontal, 9)
                                    .padding(.vertical, 5)
                                    .background(active ? DaylineTheme.green : DaylineTheme.canvas, in: RoundedRectangle(cornerRadius: 7))
                                    .buttonStyle(.plain)
                                }
                            }

                            HStack(spacing: 10) {
                                Toggle("Exact clock time", isOn: $draft.useExactClock)
                                    .toggleStyle(.checkbox)
                                    .font(.system(size: 12.5, weight: .medium))
                                if draft.useExactClock {
                                    DatePicker("", selection: $draft.clockDate, displayedComponents: .hourAndMinute)
                                        .labelsHidden()
                                }
                            }
                        }
                    }

                    fieldGroup("Notes") {
                        TextEditor(text: $draft.notes)
                            .font(.system(size: 13))
                            .frame(height: 60)
                            .padding(4)
                            .background(DaylineTheme.canvas, in: RoundedRectangle(cornerRadius: 8))
                            .overlay(RoundedRectangle(cornerRadius: 8).stroke(DaylineTheme.lineStrong, lineWidth: 1))
                    }

                    fieldGroup("Small steps (one per line)") {
                        TextEditor(text: $draft.stepsText)
                            .font(.system(size: 13))
                            .frame(height: 76)
                            .padding(4)
                            .background(DaylineTheme.canvas, in: RoundedRectangle(cornerRadius: 8))
                            .overlay(RoundedRectangle(cornerRadius: 8).stroke(DaylineTheme.lineStrong, lineWidth: 1))
                    }
                }
            }

            Divider()

            HStack {
                Button(role: .destructive) {
                    store.deleteTask(task.id)
                    dismiss()
                } label: {
                    Label("Delete", systemImage: "trash")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(DaylineTheme.overdue)
                }
                .buttonStyle(.plain)

                Spacer()

                if !task.isCompleted {
                    Button(action: {
                        saveChanges()
                        if let fresh = store.tasks.first(where: { $0.id == task.id }) {
                            store.startFocus(for: fresh)
                        }
                        dismiss()
                    }) {
                        Label("Focus", systemImage: "play.fill")
                    }
                    .buttonStyle(SecondaryActionButtonStyle())
                }

                Button("Cancel") { dismiss() }
                    .buttonStyle(SecondaryActionButtonStyle())

                Button("Save") {
                    saveChanges()
                    dismiss()
                }
                .buttonStyle(PrimaryActionButtonStyle())
                .disabled(draft.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                .keyboardShortcut(.return, modifiers: .command)
            }
        }
        .padding(20)
        .frame(width: 520, height: 590)
        .background(DaylineTheme.surface)
    }

    private func fieldGroup<Content: View>(_ label: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(label)
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(DaylineTheme.mutedStrong)
            content()
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func dateField(_ label: String, value: Binding<String>) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack {
                Text(label)
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(DaylineTheme.mutedStrong)
                Spacer()
                Button("Today") { value.wrappedValue = store.today }
                    .font(.system(size: 11, weight: .semibold))
                    .buttonStyle(.plain)
                    .foregroundStyle(DaylineTheme.green)
                Button("Tmrw") { value.wrappedValue = DateHelpers.daysFrom(store.today, offset: 1) }
                    .font(.system(size: 11, weight: .semibold))
                    .buttonStyle(.plain)
                    .foregroundStyle(DaylineTheme.green)
                Button("Clear") { value.wrappedValue = "" }
                    .font(.system(size: 11, weight: .semibold))
                    .buttonStyle(.plain)
                    .foregroundStyle(DaylineTheme.muted)
            }
            TextField("YYYY-MM-DD", text: value)
                .textFieldStyle(.roundedBorder)
        }
        .frame(maxWidth: .infinity)
    }

    private func saveChanges() {
        var copy = task
        copy.title = String(draft.title.trimmingCharacters(in: .whitespacesAndNewlines).prefix(140))
        copy.space = draft.space
        copy.priority = draft.priority
        copy.due = DateHelpers.validDate(draft.due)
        copy.plan = DateHelpers.validDate(draft.plan)
        if draft.useExactClock {
            let comps = Calendar.current.dateComponents([.hour, .minute], from: draft.clockDate)
            copy.dueTime = String(format: "%02d:%02d", comps.hour ?? 9, comps.minute ?? 0)
            if copy.due.isEmpty { copy.due = store.today }
        } else {
            copy.dueTime = DateHelpers.validDueTime(draft.dueTime)
            if !copy.dueTime.isEmpty && copy.due.isEmpty { copy.due = store.today }
        }
        let parsedMins = Int(draft.minutesText.trimmingCharacters(in: .whitespacesAndNewlines))
        copy.minutes = parsedMins.flatMap { (1...480).contains($0) ? $0 : nil }
        copy.notes = String(draft.notes.trimmingCharacters(in: .whitespacesAndNewlines).prefix(1800))

        let existingByTitle = Dictionary(grouping: task.steps, by: { $0.title.lowercased() })
        let lines = draft.stepsText
            .components(separatedBy: .newlines)
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
            .prefix(20)
        copy.steps = lines.map { line in
            if let existing = existingByTitle[line.lowercased()]?.first {
                return existing
            }
            return TaskStep(title: String(line.prefix(140)))
        }
        store.updateTask(copy, toast: "Saved “\(copy.title)”")
    }
}
