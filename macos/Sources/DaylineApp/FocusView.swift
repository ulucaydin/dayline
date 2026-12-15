import DaylineCore
import SwiftUI

struct FocusView: View {
    @Bindable var store: DaylineStore
    @FocusState private var timerFocused: Bool
    @StateObject private var newStepTitle = StateBox("")

    var body: some View {
        Group {
            if let task = store.focusedTask, let session = store.focusSession {
                let remaining = session.currentRemaining(now: store.timerTick)
                let percent = session.percentRemaining(now: store.timerTick)
                let activePreset = Int(round(Double(session.durationSeconds) / 60.0))

                VStack(spacing: 18) {
                    HStack {
                        Text("Focus mode")
                            .font(.system(size: 17, weight: .bold))
                            .foregroundStyle(DaylineTheme.ink)
                        Spacer()
                        Button(action: { store.isFocusSheetOpen = false }) {
                            Image(systemName: "xmark")
                                .font(.system(size: 12, weight: .bold))
                                .foregroundStyle(DaylineTheme.muted)
                                .frame(width: 26, height: 26)
                        }
                        .buttonStyle(.plain)
                    }

                    VStack(spacing: 6) {
                        TagPill(
                            text: task.space.label,
                            dotColor: DaylineTheme.spaceForeground(task.space),
                            foreground: DaylineTheme.spaceForeground(task.space),
                            background: DaylineTheme.spaceBackground(task.space)
                        )
                        Text(task.title)
                            .font(.system(size: 20, weight: .bold))
                            .foregroundStyle(DaylineTheme.ink)
                            .multilineTextAlignment(.center)
                        if !task.notes.isEmpty {
                            Text(task.notes)
                                .font(.system(size: 13))
                                .foregroundStyle(DaylineTheme.muted)
                                .multilineTextAlignment(.center)
                                .lineLimit(3)
                        }
                    }

                    // Timer card
                    VStack(spacing: 14) {
                        Text(DateHelpers.formatCountdown(remaining))
                            .font(.system(size: 52, weight: .bold, design: .rounded))
                            .monospacedDigit()
                            .foregroundStyle(DaylineTheme.green)

                        GeometryReader { geo in
                            ZStack(alignment: .leading) {
                                Capsule().fill(DaylineTheme.line)
                                Capsule()
                                    .fill(DaylineTheme.green)
                                    .frame(width: geo.size.width * (percent / 100.0))
                            }
                        }
                        .frame(height: 6)
                        .padding(.horizontal, 16)

                        HStack(spacing: 8) {
                            Button(action: { store.toggleFocusTimer() }) {
                                Label(session.isRunning ? "Pause" : "Resume", systemImage: session.isRunning ? "pause.fill" : "play.fill")
                            }
                            .buttonStyle(SecondaryActionButtonStyle(compact: true))

                            .focusable()
                            .focused($timerFocused)
                            .onAppear { DispatchQueue.main.async { timerFocused = true } }

                            Button("+5m") { store.extendFocus(minutes: 5) }
                                .buttonStyle(SecondaryActionButtonStyle(compact: true))

                            Button(action: { store.resetFocus() }) {
                                Image(systemName: "arrow.counterclockwise")
                            }
                            .buttonStyle(SecondaryActionButtonStyle(compact: true))
                            .help("Reset timer")
                        }

                        HStack(spacing: 6) {
                            ForEach([5, 10, 15, 25], id: \.self) { mins in
                                Button("\(mins)m") { store.resetFocus(minutes: mins) }
                                    .font(.system(size: 12, weight: .semibold))
                                    .foregroundStyle(activePreset == mins ? DaylineTheme.green : DaylineTheme.mutedStrong)
                                    .padding(.horizontal, 10)
                                    .padding(.vertical, 5)
                                    .background(activePreset == mins ? DaylineTheme.surface : Color.clear, in: RoundedRectangle(cornerRadius: 7))
                                    .overlay(RoundedRectangle(cornerRadius: 7).stroke(activePreset == mins ? DaylineTheme.lineStrong : Color.clear, lineWidth: 1))
                                    .buttonStyle(.plain)
                            }
                        }
                        .padding(4)
                        .background(DaylineTheme.canvas.opacity(0.8), in: RoundedRectangle(cornerRadius: 9))
                    }
                    .padding(18)
                    .frame(maxWidth: .infinity)
                    .background(DaylineTheme.greenSoft.opacity(0.65), in: RoundedRectangle(cornerRadius: 14))

                    // Small steps
                    VStack(alignment: .leading, spacing: 8) {
                        Text("Small steps")
                            .font(.system(size: 13.5, weight: .bold))
                            .foregroundStyle(DaylineTheme.ink)

                        if task.steps.isEmpty {
                            Text("Stuck? Write the smallest 2-minute physical step below.")
                                .font(.system(size: 12.5))
                                .foregroundStyle(DaylineTheme.muted)
                        } else {
                            ScrollView {
                                VStack(alignment: .leading, spacing: 6) {
                                    ForEach(task.steps) { step in
                                        Button(action: { store.toggleStep(taskId: task.id, stepId: step.id) }) {
                                            HStack(spacing: 8) {
                                                Image(systemName: step.done ? "checkmark.square.fill" : "square")
                                                    .foregroundStyle(step.done ? DaylineTheme.green : DaylineTheme.muted)
                                                Text(step.title)
                                                    .font(.system(size: 13))
                                                    .foregroundStyle(step.done ? DaylineTheme.muted : DaylineTheme.ink)
                                                    .strikethrough(step.done)
                                                Spacer()
                                            }
                                        }
                                        .buttonStyle(.plain)
                                    }
                                }
                            }
                            .frame(maxHeight: 110)
                        }

                        HStack(spacing: 8) {
                            TextField("Add a tiny next step…", text: $newStepTitle.value)
                                .textFieldStyle(.plain)
                                .font(.system(size: 13))
                                .onSubmit { addStep(taskId: task.id) }
                            Button(action: { addStep(taskId: task.id) }) {
                                Image(systemName: "plus")
                                    .font(.system(size: 12, weight: .bold))
                                    .foregroundStyle(DaylineTheme.green)
                            }
                            .buttonStyle(.plain)
                        }
                        .padding(.horizontal, 10)
                        .padding(.vertical, 8)
                        .background(DaylineTheme.canvas, in: RoundedRectangle(cornerRadius: 9))
                        .overlay(RoundedRectangle(cornerRadius: 9).stroke(DaylineTheme.lineStrong, lineWidth: 1))
                    }

                    // Bottom actions
                    HStack {
                        Button(action: { store.deferToTomorrow(task.id) }) {
                            Label("Tomorrow", systemImage: "calendar")
                                .font(.system(size: 13, weight: .semibold))
                                .foregroundStyle(DaylineTheme.mutedStrong)
                        }
                        .buttonStyle(.plain)

                        Spacer()

                        Button("Back") { store.isFocusSheetOpen = false }
                            .buttonStyle(SecondaryActionButtonStyle())

                        Button(action: { store.toggleComplete(task.id) }) {
                            Label("Mark done", systemImage: "checkmark")
                        }
                        .buttonStyle(PrimaryActionButtonStyle())
                    }
                }
                .padding(22)
                .frame(width: 470)
                .background(DaylineTheme.surface)
            } else {
                VStack(spacing: 12) {
                    Text("No active focus session")
                        .font(.headline)
                    Button("Close") { store.isFocusSheetOpen = false }
                        .buttonStyle(SecondaryActionButtonStyle())
                }
                .padding(28)
            }
        }
    }

    private func addStep(taskId: String) {
        let clean = newStepTitle.value.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty else { return }
        store.addStep(taskId: taskId, title: clean)
        newStepTitle.value = ""
    }
}
