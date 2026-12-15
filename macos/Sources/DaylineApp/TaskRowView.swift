import DaylineCore
import SwiftUI

struct TaskRowView: View {
    let task: DaylineTask
    @Bindable var store: DaylineStore
    var showPlanToday: Bool = false

    @StateObject private var isHovering = StateBox(false)

    private var isOverdue: Bool {
        !task.isCompleted && !task.due.isEmpty && task.due < store.today
    }

    var body: some View {
        HStack(alignment: .center, spacing: 12) {
            Button(action: { withAnimation(.spring(duration: 0.2)) { store.toggleComplete(task.id) } }) {
                ZStack {
                    Circle()
                        .stroke(task.isCompleted ? DaylineTheme.green : DaylineTheme.lineStrong, lineWidth: 1.75)
                        .frame(width: 20, height: 20)
                    if task.isCompleted {
                        Circle()
                            .fill(DaylineTheme.green)
                            .frame(width: 20, height: 20)
                        Image(systemName: "checkmark")
                            .font(.system(size: 10, weight: .bold))
                            .foregroundStyle(.white)
                    }
                }
            }
            .buttonStyle(.plain)
            .help(task.isCompleted ? "Mark incomplete" : "Mark done")

            VStack(alignment: .leading, spacing: 5) {
                Text(task.title)
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(task.isCompleted ? DaylineTheme.muted : DaylineTheme.ink)
                    .strikethrough(task.isCompleted)
                    .lineLimit(2)

                HStack(spacing: 6) {
                    TagPill(
                        text: task.space.label,
                        dotColor: DaylineTheme.spaceForeground(task.space),
                        foreground: DaylineTheme.spaceForeground(task.space),
                        background: DaylineTheme.spaceBackground(task.space)
                    )

                    if !task.due.isEmpty {
                        let timeSuffix = task.dueTime.isEmpty ? "" : " · \(DateHelpers.dueTimeText(task.dueTime))"
                        TagPill(
                            text: "Due \(DateHelpers.dateText(task.due, today: store.today))\(timeSuffix)",
                            foreground: isOverdue ? DaylineTheme.overdue : (task.due == store.today ? DaylineTheme.warm : DaylineTheme.mutedStrong),
                            background: isOverdue ? DaylineTheme.overdueSoft : (task.due == store.today ? DaylineTheme.warmSoft : DaylineTheme.canvas)
                        )
                    } else if !task.plan.isEmpty {
                        TagPill(
                            text: DateHelpers.dateText(task.plan, today: store.today),
                            icon: "calendar",
                            foreground: DaylineTheme.mutedStrong,
                            background: DaylineTheme.canvas
                        )
                    }

                    if let mins = task.minutes {
                        Label("\(mins)m", systemImage: "clock")
                            .font(.system(size: 11.5, weight: .medium))
                            .foregroundStyle(DaylineTheme.muted)
                    }

                    if task.priority == .high {
                        TagPill(
                            text: "High",
                            icon: "flag.fill",
                            foreground: DaylineTheme.warm,
                            background: DaylineTheme.warmSoft
                        )
                    }

                    if !task.steps.isEmpty {
                        Label("\(task.completedStepsCount)/\(task.steps.count)", systemImage: "checklist")
                            .font(.system(size: 11.5, weight: .medium))
                            .foregroundStyle(DaylineTheme.muted)
                    }
                }
            }
            .contentShape(Rectangle())
            .onTapGesture {
                store.editingTask = task
            }

            Spacer(minLength: 6)

            HStack(spacing: 4) {
                if showPlanToday && !task.isCompleted {
                    Button("Today") { store.planForToday(task.id) }
                        .buttonStyle(SecondaryActionButtonStyle(compact: true))
                }
                if !task.isCompleted {
                    Button(action: { store.startFocus(for: task) }) {
                        Image(systemName: "play.fill")
                            .font(.system(size: 11))
                            .foregroundStyle(DaylineTheme.mutedStrong)
                            .frame(width: 28, height: 28)
                            .background(isHovering.value ? DaylineTheme.greenSoft : Color.clear, in: RoundedRectangle(cornerRadius: 7))
                    }
                    .buttonStyle(.plain)
                    .help("Start focus session")
                }

                Menu {
                    Button("Edit task") { store.editingTask = task }
                    if !task.isCompleted {
                        Button("Start focus") { store.startFocus(for: task) }
                        Button("Move to tomorrow") { store.deferToTomorrow(task.id) }
                        if task.plan != store.today {
                            Button("Plan for today") { store.planForToday(task.id) }
                        }
                    }
                    Button(task.isCompleted ? "Reopen task" : "Mark done") {
                        store.toggleComplete(task.id)
                    }
                    Divider()
                    Button("Delete", role: .destructive) { store.deleteTask(task.id) }
                } label: {
                    Image(systemName: "ellipsis")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(DaylineTheme.muted)
                        .frame(width: 28, height: 28)
                }
                .menuStyle(.borderlessButton)
                .menuIndicator(.hidden)
                .frame(width: 28)
            }
            .opacity(isHovering.value || showPlanToday ? 1 : 0.65)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 11)
        .background(isHovering.value ? DaylineTheme.canvas.opacity(0.6) : DaylineTheme.surface)
        .onHover { isHovering.value = $0 }
        .contextMenu {
            Button("Edit task") { store.editingTask = task }
            if !task.isCompleted {
                Button("Start focus") { store.startFocus(for: task) }
                Button("Move to tomorrow") { store.deferToTomorrow(task.id) }
            }
            Button(task.isCompleted ? "Reopen" : "Mark done") { store.toggleComplete(task.id) }
            Divider()
            Button("Delete", role: .destructive) { store.deleteTask(task.id) }
        }
    }
}
