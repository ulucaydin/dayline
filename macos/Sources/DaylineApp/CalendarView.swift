import AppKit
import DaylineCore
import SwiftUI
import UniformTypeIdentifiers

struct CalendarWorkspaceView: View {
    @Bindable var store: DaylineStore
    @StateObject private var dropDay = StateBox("")
    @StateObject private var cellBounds = StateBox([String: CGRect]())
    @StateObject private var dragged = StateBox<(title: String, point: CGPoint)?>(nil)
    private let weekdays = ["MON", "TUE", "WED", "THU", "FRI", "SAT", "SUN"]

    private var gridDates: [(iso: String, inMonth: Bool)] {
        let firstOfMonth = "\(store.calendarMonth)-01"
        let leading = DateHelpers.mondayIndex(for: firstOfMonth) ?? 0
        let parts = store.calendarMonth.split(separator: "-")
        let y = Int(parts.first ?? "2026") ?? 2026
        let m = Int(parts.last ?? "1") ?? 1
        let daysInMonth = DateHelpers.lastDayOfMonth(year: y, month: m)
        let totalCells = ((leading + daysInMonth + 6) / 7) * 7
        return (0..<totalCells).map { idx in
            let iso = DateHelpers.daysFrom(firstOfMonth, offset: idx - leading)
            return (iso, iso.hasPrefix(store.calendarMonth))
        }
    }

    private func tasksForDay(_ iso: String) -> [DaylineTask] {
        let matching = store.openTasks.filter { $0.calendarDay == iso }
        return SmartRanker.orderTasks(matching, today: store.today, sort: .date)
    }

    var body: some View {
        let selectedTasks = tasksForDay(store.selectedCalendarDate)
        let selectedMins = selectedTasks.compactMap(\.minutes).reduce(0, +)

        VStack(alignment: .leading, spacing: 18) {
            // Calendar Card
            VStack(alignment: .leading, spacing: 12) {
                HStack(spacing: 10) {
                    Button(action: { store.calendarMonth = DateHelpers.shiftMonth(store.calendarMonth, delta: -1) }) {
                        Image(systemName: "chevron.left")
                            .frame(width: 28, height: 28)
                    }
                    .buttonStyle(SecondaryActionButtonStyle(compact: true))

                    Text(DateHelpers.monthTitle(store.calendarMonth))
                        .font(.system(size: 17, weight: .bold))
                        .foregroundStyle(DaylineTheme.ink)
                        .frame(minWidth: 140)

                    Button(action: { store.calendarMonth = DateHelpers.shiftMonth(store.calendarMonth, delta: 1) }) {
                        Image(systemName: "chevron.right")
                            .frame(width: 28, height: 28)
                    }
                    .buttonStyle(SecondaryActionButtonStyle(compact: true))

                    if store.calendarMonth != String(store.today.prefix(7)) || store.selectedCalendarDate != store.today {
                        Button("Today") {
                            store.calendarMonth = String(store.today.prefix(7))
                            store.selectedCalendarDate = store.today
                        }
                        .buttonStyle(SecondaryActionButtonStyle(compact: true))
                    }

                    Spacer()

                    if store.gcalStatus.connected {
                        Button(action: { store.triggerGCalSync() }) {
                            Label(store.isGCalSyncing ? "Syncing…" : "Sync Google Calendar", systemImage: "arrow.triangle.2.circlepath")
                        }
                        .buttonStyle(SecondaryActionButtonStyle(compact: true))
                        .disabled(store.isGCalSyncing)
                    }

                    Button(action: exportICS) {
                        Image(systemName: "square.and.arrow.up")
                    }
                    .buttonStyle(SecondaryActionButtonStyle(compact: true))
                    .help("Export .ics calendar file")
                }

                if !store.gcalError.isEmpty {
                    Text("Google Calendar: \(store.gcalError)")
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(DaylineTheme.overdue)
                } else if !store.gcalStatus.lastSummary.isEmpty {
                    Label("Google Calendar: \(store.gcalStatus.lastSummary) (Dayline tasks only)", systemImage: "checkmark.circle.fill")
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(DaylineTheme.muted)
                }

                // Weekday headers
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 6), count: 7), spacing: 6) {
                    ForEach(weekdays, id: \.self) { wd in
                        Text(wd)
                            .font(.system(size: 10.5, weight: .bold))
                            .foregroundStyle(DaylineTheme.muted)
                            .frame(maxWidth: .infinity)
                    }
                }

                // Day grid
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 6), count: 7), spacing: 6) {
                    ForEach(gridDates, id: \.iso) { cell in
                        dayCell(iso: cell.iso, inMonth: cell.inMonth)
                            .onGeometryChange(for: CGRect.self) { $0.frame(in: .named("dayGrid")) } action: { rect in
                                cellBounds.value[cell.iso] = rect
                            }
                            .onDisappear { cellBounds.value.removeValue(forKey: cell.iso) }
                    }
                }
                .coordinateSpace(name: "dayGrid")
                .overlay {
                    if let drag = dragged.value {
                        Text(drag.title).lineLimit(1).font(.callout.bold())
                            .padding(8).background(.regularMaterial, in: RoundedRectangle(cornerRadius: 9))
                            .position(drag.point).allowsHitTesting(false)
                    }
                }
            }
            .padding(16)
            .background(DaylineTheme.surface, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).stroke(DaylineTheme.line, lineWidth: 1))

            // Selected Day Agenda
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 8) {
                    Text(DateHelpers.dayHeading(store.selectedCalendarDate))
                        .font(.system(size: 16, weight: .bold))
                        .foregroundStyle(DaylineTheme.ink)
                    if store.selectedCalendarDate == store.today {
                        TagPill(text: "Today", foreground: DaylineTheme.green, background: DaylineTheme.greenSoft)
                    }
                    Text("\(selectedTasks.count)")
                        .font(.system(size: 11.5, weight: .bold))
                        .foregroundStyle(DaylineTheme.mutedStrong)
                        .padding(.horizontal, 7)
                        .padding(.vertical, 2)
                        .background(DaylineTheme.line, in: Capsule())
                    Spacer()
                    if selectedMins > 0 {
                        Label("~\(DateHelpers.formatDuration(selectedMins))", systemImage: "clock")
                            .font(.system(size: 12.5, weight: .medium))
                            .foregroundStyle(DaylineTheme.muted)
                    }
                }

                QuickCaptureBar(
                    store: store,
                    placeholder: "Add a task for \(DateHelpers.dateText(store.selectedCalendarDate, today: store.today))…",
                    defaultDue: store.selectedCalendarDate
                )

                VStack(spacing: 0) {
                    if selectedTasks.isEmpty {
                        VStack(spacing: 6) {
                            Image(systemName: "calendar")
                                .font(.system(size: 22))
                                .foregroundStyle(DaylineTheme.muted.opacity(0.6))
                            Text("Clear day")
                                .font(.system(size: 14, weight: .bold))
                                .foregroundStyle(DaylineTheme.ink)
                            Text("Nothing scheduled for \(DateHelpers.dayHeading(store.selectedCalendarDate)).")
                                .font(.system(size: 12.5))
                                .foregroundStyle(DaylineTheme.muted)
                        }
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 28)
                    } else {
                        ForEach(Array(selectedTasks.enumerated()), id: \.element.id) { idx, task in
                            TaskRowView(task: task, store: store)
                            if idx < selectedTasks.count - 1 {
                                Divider().padding(.leading, 44)
                            }
                        }
                    }
                }
                .background(DaylineTheme.surface, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).stroke(DaylineTheme.line, lineWidth: 1))
                .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
            }
        }
    }

    private func dayCell(iso: String, inMonth: Bool) -> some View {
        let isToday = iso == store.today
        let isSelected = iso == store.selectedCalendarDate
        let dayTasks = tasksForDay(iso)
        let dayNum = Int(iso.suffix(2)) ?? 0

        return Button(action: {
            store.selectedCalendarDate = iso
            if !inMonth {
                store.calendarMonth = String(iso.prefix(7))
            }
        }) {
            VStack(alignment: .leading, spacing: 4) {
                HStack {
                    Text("\(dayNum)")
                        .font(.system(size: 12, weight: isToday || isSelected ? .bold : .semibold))
                        .foregroundStyle(isToday ? .white : (inMonth ? DaylineTheme.ink : DaylineTheme.muted.opacity(0.5)))
                        .frame(width: 22, height: 22)
                        .background(isToday ? DaylineTheme.green : Color.clear, in: Circle())
                    Spacer()
                }

                ForEach(dayTasks.prefix(2)) { task in
                    let prefix = task.due == iso && DateHelpers.isClockTime(task.dueTime) ? "\(DateHelpers.dueTimeText(task.dueTime, compact: true)) " : ""
                    Text("\(prefix)\(task.title)")
                        .font(.system(size: 10.5, weight: .semibold))
                        .foregroundStyle(DaylineTheme.spaceForeground(task.space))
                        .lineLimit(1)
                        .padding(.horizontal, 5)
                        .padding(.vertical, 2)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(DaylineTheme.spaceBackground(task.space), in: RoundedRectangle(cornerRadius: 5))
                        .contentShape(Rectangle())
                        .highPriorityGesture(DragGesture(minimumDistance: 4, coordinateSpace: .named("dayGrid"))
                            .onChanged { value in
                                dragged.value = (task.title, value.location)
                                dropDay.value = day(at: value.location) ?? ""
                            }
                            .onEnded { value in
                                dragged.value = nil
                                dropDay.value = ""
                                if let target = day(at: value.location), target != iso {
                                    move(task.id, to: target)
                                }
                            })
                        .help("Drag to another day to change the plan")
                }

                if dayTasks.count > 2 {
                    Text("+\(dayTasks.count - 2)")
                        .font(.system(size: 10, weight: .bold))
                        .foregroundStyle(DaylineTheme.muted)
                        .padding(.leading, 3)
                }

                Spacer(minLength: 0)
            }
            .padding(6)
            .frame(maxWidth: .infinity, minHeight: 82, alignment: .topLeading)
            .contentShape(Rectangle())
            .background(
                isSelected ? DaylineTheme.greenSoft.opacity(0.6) : (inMonth ? DaylineTheme.surface : DaylineTheme.canvas.opacity(0.5)),
                in: RoundedRectangle(cornerRadius: 10, style: .continuous)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .stroke(isSelected ? DaylineTheme.green : DaylineTheme.line, lineWidth: isSelected ? 1.5 : 1)
            )
        }
        .buttonStyle(.plain)
        .overlay {
            if dropDay.value == iso {
                RoundedRectangle(cornerRadius: 10).stroke(DaylineTheme.green, lineWidth: 3).allowsHitTesting(false)
            }
        }
        .dropDestination(for: TaskDrag.self) { items, _ in
            guard let item = items.first, item.session == store.dragSession,
                  store.openTasks.contains(where: { $0.id == item.id }) else { return false }
            move(item.id, to: iso)
            return true
        } isTargeted: { over in
            if over { dropDay.value = iso }
            else if dropDay.value == iso { dropDay.value = "" }
        }
    }

    private func day(at point: CGPoint) -> String? {
        cellBounds.value.first { $0.value.contains(point) }?.key
    }

    private func move(_ id: String, to iso: String) {
        store.reschedule(id, to: iso)
        store.selectedCalendarDate = iso
        store.calendarMonth = String(iso.prefix(7))
    }

    private func exportICS() {
        let panel = NSSavePanel()
        panel.nameFieldStringValue = "dayline-tasks.ics"
        panel.allowedContentTypes = [UTType(filenameExtension: "ics") ?? .plainText]
        if panel.runModal() == .OK, let url = panel.url {
            let ics = CalendarExporter.buildICS(tasks: store.tasks, keepCompleted: store.gcalStatus.keepCompleted)
            try? ics.write(to: url, atomically: true, encoding: .utf8)
            store.showToast("Exported calendar .ics file")
        }
    }
}
