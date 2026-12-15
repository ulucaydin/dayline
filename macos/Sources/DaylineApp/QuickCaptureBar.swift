import DaylineCore
import SwiftUI

struct QuickCaptureBar: View {
    @Bindable var store: DaylineStore
    var placeholder: String = "Add a task… e.g. Submit expenses by the end of this week #work p1 15m"
    var defaultSpace: TaskSpace = .inbox
    var defaultDue: String = ""
    var defaultPlan: String = ""
    var autoFocus: Bool = false
    var onSubmitted: ((DaylineTask) -> Void)? = nil

    @StateObject private var textBox = StateBox("")
    @FocusState private var isFocused: Bool

    private var parsed: ParsedCapture? {
        let trimmed = textBox.value.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        return CaptureParser.parse(trimmed, today: store.today)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 10) {
                Image(systemName: "plus")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(DaylineTheme.muted)

                TextField(placeholder, text: $textBox.value)
                    .textFieldStyle(.plain)
                    .font(.system(size: 14.5))
                    .foregroundStyle(DaylineTheme.ink)
                    .focused($isFocused)
                    .onSubmit(submit)

                if !textBox.value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    Button("Add", action: submit)
                        .buttonStyle(PrimaryActionButtonStyle(compact: true))
                        .keyboardShortcut(.return, modifiers: [])
                }

                Button(action: toggleSpeech) {
                    HStack(spacing: 5) {
                        Image(systemName: store.speech.isListening ? "waveform" : "mic.fill")
                            .symbolEffect(.variableColor.iterative, isActive: store.speech.isListening)
                        Text(store.speech.isListening ? "Stop" : (store.speech.isTranscribing ? "…" : "Speak"))
                    }
                }
                .buttonStyle(PrimaryActionButtonStyle(compact: true))
                .tint(store.speech.isListening ? DaylineTheme.overdue : DaylineTheme.green)
                .help("Dictate task (\(store.voiceProvider.label))")
            }

            if let parsed {
                CapturePreviewChips(
                    parsed: parsed,
                    defaultSpace: defaultSpace,
                    defaultDue: defaultDue,
                    today: store.today
                )
            }

            if !store.speech.errorMessage.isEmpty {
                Text(store.speech.errorMessage)
                    .font(.system(size: 11.5))
                    .foregroundStyle(DaylineTheme.overdue)
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 11)
        .background(DaylineTheme.surface, in: RoundedRectangle(cornerRadius: 13, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 13, style: .continuous)
                .stroke(isFocused ? DaylineTheme.green : DaylineTheme.lineStrong, lineWidth: isFocused ? 1.5 : 1)
        )
        .shadow(color: .black.opacity(0.04), radius: 6, y: 2)
        .onAppear {
            if autoFocus {
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) {
                    isFocused = true
                }
            }
        }
    }

    private func submit() {
        if store.speech.isListening { store.speech.stop() }
        if let created = store.addFromCapture(textBox.value, defaultSpace: defaultSpace, defaultDue: defaultDue, defaultPlan: defaultPlan) {
            textBox.value = ""
            onSubmitted?(created)
        }
    }

    private func toggleSpeech() {
        if store.speech.isListening {
            store.speech.stop()
        } else {
            store.speech.start(provider: store.voiceProvider, serverURL: store.serverURL) { liveText in
                self.textBox.value = liveText
            }
        }
    }
}

struct CapturePreviewChips: View {
    let parsed: ParsedCapture
    let defaultSpace: TaskSpace
    let defaultDue: String
    let today: String

    var body: some View {
        let space = parsed.space ?? defaultSpace
        let due = parsed.due ?? (!defaultDue.isEmpty ? defaultDue : (parsed.dueTime != nil ? today : ""))
        let dueTime = parsed.dueTime ?? ""

        HStack(spacing: 6) {
            TagPill(
                text: space.label,
                dotColor: DaylineTheme.spaceForeground(space),
                foreground: DaylineTheme.spaceForeground(space),
                background: DaylineTheme.spaceBackground(space)
            )
            if !due.isEmpty {
                let timePart = dueTime.isEmpty ? "" : " · \(DateHelpers.dueTimeText(dueTime))"
                TagPill(
                    text: "Due \(DateHelpers.dateText(due, today: today))\(timePart)",
                    icon: "calendar",
                    foreground: DaylineTheme.mutedStrong,
                    background: DaylineTheme.canvas
                )
            }
            if let prio = parsed.priority, prio != .normal {
                TagPill(
                    text: prio.label,
                    icon: "flag.fill",
                    foreground: prio == .high ? DaylineTheme.warm : DaylineTheme.muted,
                    background: prio == .high ? DaylineTheme.warmSoft : DaylineTheme.canvas
                )
            }
            if let mins = parsed.minutes {
                TagPill(
                    text: "\(mins) min",
                    icon: "clock",
                    foreground: DaylineTheme.mutedStrong,
                    background: DaylineTheme.canvas
                )
            }
            Spacer(minLength: 0)
        }
    }
}
