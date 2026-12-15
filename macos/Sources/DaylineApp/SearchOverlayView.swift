import DaylineCore
import SwiftUI

struct SearchOverlayView: View {
    @Bindable var store: DaylineStore
    @Environment(\.dismiss) private var dismiss
    @StateObject private var query = StateBox("")
    @FocusState private var isFocused: Bool

    private var results: [DaylineTask] {
        let terms = query.value.lowercased().split(whereSeparator: \.isWhitespace).map(String.init)
        let pool = store.tasks.filter { !$0.sample }
        let matched = terms.isEmpty ? pool : pool.filter { task in
            let steps = task.steps.map(\.title).joined(separator: " ")
            let hay = "\(task.title) \(task.notes) \(task.space.label) \(steps)".lowercased()
            return terms.allSatisfy { hay.contains($0) }
        }
        return matched.sorted {
            if $0.isCompleted != $1.isCompleted { return !$0.isCompleted }
            return $0.updatedAt > $1.updatedAt
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 8) {
                Image(systemName: "magnifyingglass")
                    .foregroundStyle(DaylineTheme.muted)
                TextField("Search tasks, notes, or spaces…", text: $query.value)
                    .textFieldStyle(.plain)
                    .font(.system(size: 15))
                    .focused($isFocused)
                    .onSubmit {
                        if let first = results.first {
                            dismiss()
                            store.editingTask = first
                        }
                    }
                Button("Esc") { dismiss() }
                    .font(.system(size: 11, weight: .semibold, design: .monospaced))
                    .foregroundStyle(DaylineTheme.muted)
                    .buttonStyle(.plain)
            }
            .padding(12)
            .background(DaylineTheme.canvas, in: RoundedRectangle(cornerRadius: 10))

            ScrollView {
                VStack(spacing: 4) {
                    if results.isEmpty {
                        Text("No matching tasks.")
                            .font(.system(size: 13))
                            .foregroundStyle(DaylineTheme.muted)
                            .padding(.vertical, 24)
                    } else {
                        ForEach(results.prefix(20)) { task in
                            Button(action: {
                                dismiss()
                                store.editingTask = task
                            }) {
                                HStack(spacing: 10) {
                                    Image(systemName: task.isCompleted ? "checkmark.circle.fill" : task.space.sfSymbol)
                                        .foregroundStyle(task.isCompleted ? DaylineTheme.green : DaylineTheme.mutedStrong)
                                    Text(task.title)
                                        .font(.system(size: 13.5, weight: .medium))
                                        .foregroundStyle(DaylineTheme.ink)
                                        .lineLimit(1)
                                    Spacer()
                                    if !task.due.isEmpty {
                                        Text(DateHelpers.dateText(task.due, today: store.today))
                                            .font(.system(size: 11.5))
                                            .foregroundStyle(DaylineTheme.muted)
                                    }
                                    TagPill(
                                        text: task.space.label,
                                        foreground: DaylineTheme.spaceForeground(task.space),
                                        background: DaylineTheme.spaceBackground(task.space)
                                    )
                                }
                                .padding(.horizontal, 10)
                                .padding(.vertical, 8)
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
            }
            .frame(maxHeight: 300)
        }
        .padding(16)
        .frame(width: 480)
        .background(DaylineTheme.surface)
        .onAppear { isFocused = true }
    }
}
