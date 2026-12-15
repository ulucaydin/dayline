import AppKit
import DaylineCore
import SwiftUI

private final class FloatingCapturePanel: NSPanel {
    var onEscape: (() -> Void)?
    override func sendEvent(_ event: NSEvent) {
        if event.type == .keyDown, event.keyCode == 53 { onEscape?(); return }
        super.sendEvent(event)
    }
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
}

@MainActor
final class QuickCapturePanelController: NSObject, NSWindowDelegate {
    private var panel: FloatingCapturePanel?
    private let store: DaylineStore

    init(store: DaylineStore) {
        self.store = store
        super.init()
    }

    private var voicePanel = false
    private var closeTimer: Task<Void, Never>?

    func toggle() {
        switch store.speech.phase {
        case .starting: hide()
        case .listening: store.speech.stop()
        case .finishing: break
        case .idle: listen()
        }
    }

    func listen(space: TaskSpace = .inbox, due: String = "", plan: String = "") {
        let speech = store.speech
        guard speech.phase == .idle else { return }
        voicePanel = true
        present(VoicePanel(store: store, retry: { [weak self] in self?.listen(space: space, due: due, plan: plan) },
                           cancel: { [weak self] in self?.hide() }))
        speech.start(provider: store.voiceProvider, serverURL: store.serverURL, minutes: store.voiceLimit,
                     available: store.captureAvailability.providers[store.voiceProvider.rawValue]) { [weak self] result, notice in
            guard let self else { return }
            let batch = store.saveVoice(result, space: space, due: due, plan: plan)
            let change = store.changeNumber
            present(VoiceReceipt(store: store, tasks: batch, change: change, notice: notice, close: { [weak self] in self?.hide() }))
            closeTimer = Task { [weak self] in
                try? await Task.sleep(for: .seconds(batch.count > 1 || !notice.isEmpty ? 8 : 5))
                if !Task.isCancelled { self?.hide() }
            }
        }
    }

    func show() {
        guard store.speech.phase == .idle else { return }
        voicePanel = false
        present(QuickCapturePanelView(store: store, onClose: { [weak self] in self?.hide() }))
    }

    private func present<Content: View>(_ content: Content) {
        closeTimer?.cancel()
        if panel == nil {
            let created = FloatingCapturePanel(
                contentRect: NSRect(x: 0, y: 0, width: 620, height: 150),
                styleMask: [.nonactivatingPanel, .borderless],
                backing: .buffered,
                defer: false
            )
            created.level = .floating
            created.isFloatingPanel = true
            created.hidesOnDeactivate = false
            created.isOpaque = false
            created.backgroundColor = .clear
            created.hasShadow = true
            created.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient]
            created.delegate = self
            created.onEscape = { [weak self] in self?.hide() }
            self.panel = created
        }

        guard let panel else { return }
        let hosting = NSHostingView(rootView: content.environment(\.colorScheme, .light))
        panel.contentView = hosting
        panel.setContentSize(hosting.fittingSize)

        if let screen = NSScreen.main ?? NSScreen.screens.first {
            let vis = screen.visibleFrame
            let x = vis.midX - 310
            let y = vis.maxY - 100 - panel.frame.height
            panel.setFrameOrigin(NSPoint(x: x, y: y))
        }

        panel.makeKeyAndOrderFront(nil)
    }

    func hide() {
        closeTimer?.cancel()
        store.speech.cancel()
        panel?.orderOut(nil)
    }

    func windowDidResignKey(_ notification: Notification) {
        if !voicePanel { hide() }
    }
}

private struct QuickCapturePanelView: View {
    @Bindable var store: DaylineStore
    var onClose: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Image(systemName: "sunrise.fill")
                    .font(.system(size: 12, weight: .bold))
                    .foregroundStyle(DaylineTheme.green)
                Text("Dayline Quick Capture")
                    .font(.system(size: 12, weight: .bold))
                    .foregroundStyle(DaylineTheme.mutedStrong)
                Spacer()
                Text("Return to save · Esc to close")
                    .font(.system(size: 11))
                    .foregroundStyle(DaylineTheme.muted)
            }

            QuickCaptureBar(
                store: store,
                placeholder: "Capture anything… e.g. Call Alex tomorrow at 3pm #work p1 15m",
                defaultSpace: .inbox,
                autoFocus: true,
                onSubmitted: { _ in onClose() }
            )
        }
        .padding(16)
        .frame(width: 620)
        .background(.ultraThickMaterial, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .stroke(DaylineTheme.lineStrong, lineWidth: 1)
        )
        .onExitCommand(perform: onClose)
    }
}

private struct VoicePanel: View {
    @Bindable var store: DaylineStore
    let retry: () -> Void
    let cancel: () -> Void

    var body: some View {
        let speech = store.speech
        HStack(spacing: 16) {
            Image(systemName: "waveform")
                .font(.system(size: 24, weight: .medium))
                .symbolEffect(.variableColor.iterative, isActive: speech.phase == .listening)
                .foregroundStyle(DaylineTheme.green)
                .frame(width: 48, height: 48)
                .background(DaylineTheme.greenSoft, in: Circle())
            VStack(alignment: .leading, spacing: 6) {
                Group {
                    switch speech.phase {
                    case .starting: Text("Starting microphone…")
                    case .listening: Text("Listening · \(speech.activeProvider.label)")
                    case .finishing: Text(speech.fallbackNotice.isEmpty ? "Finishing capture…" : "Finishing on this Mac…")
                    case .idle: Text("Nothing saved")
                    }
                }
                .font(.system(size: 14, weight: .bold))
                if !speech.fallbackNotice.isEmpty {
                    Text(speech.fallbackNotice).font(.caption).foregroundStyle(DaylineTheme.mutedStrong)
                }
                let hint = speech.phase == .listening ? "⌥Space to save · Esc to cancel" : "Esc to cancel"
                Text(!speech.errorMessage.isEmpty ? speech.errorMessage :
                        (speech.transcript.isEmpty ? hint : speech.transcript))
                    .font(.system(size: 13))
                    .lineLimit(speech.fallbackNotice.isEmpty ? 3 : 2)
                    .truncationMode(speech.errorMessage.isEmpty ? .head : .tail)
                    .foregroundStyle(DaylineTheme.mutedStrong)
            }
            Spacer()
            if speech.phase == .listening {
                Button("Stop & save") { speech.stop() }
                    .buttonStyle(PrimaryActionButtonStyle())
            } else if speech.phase == .idle {
                Button("Retry", action: retry).buttonStyle(PrimaryActionButtonStyle())
            } else {
                ProgressView().controlSize(.small)
            }
            Button(action: cancel) { Image(systemName: "xmark").frame(width: 24, height: 24) }
                .buttonStyle(.plain).help("Cancel capture (Esc)")
        }
        .padding(20)
        .frame(width: 620, height: 142)
        .foregroundStyle(DaylineTheme.ink)
        .background(DaylineTheme.surface, in: RoundedRectangle(cornerRadius: 18))
    }
}

private struct VoiceReceipt: View {
    @Bindable var store: DaylineStore
    let tasks: [DaylineTask]
    let change: Int
    let notice: String
    let close: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Label(tasks.isEmpty ? "No new task found. Try a clear action." :
                        (tasks.count == 1 ? "Task added" : "\(tasks.count) tasks added"),
                      systemImage: tasks.isEmpty ? "info.circle" : "checkmark.circle.fill")
                    .font(.headline)
                    .foregroundStyle(DaylineTheme.green)
                Spacer()
                if !tasks.isEmpty {
                    Button("Undo") { store.undoCapture(tasks, change: change); close() }
                        .buttonStyle(SecondaryActionButtonStyle(compact: true))
                        .disabled(change != store.changeNumber)
                }
                Button(action: close) { Image(systemName: "xmark").frame(width: 24, height: 24) }.buttonStyle(.plain)
            }
            if !notice.isEmpty {
                Text("Processed on this Mac · \(notice)").font(.caption).foregroundStyle(DaylineTheme.mutedStrong)
            }
            ForEach(tasks.prefix(5)) { task in
                HStack {
                    Text(task.title).lineLimit(1)
                    Spacer()
                    if task.priority == .high { Image(systemName: "flag.fill").foregroundStyle(DaylineTheme.warm) }
                    if !task.due.isEmpty {
                        Text(DateHelpers.dateText(task.due, today: store.today) + " " + DateHelpers.dueTimeText(task.dueTime))
                    }
                    TagPill(text: task.space.label, foreground: DaylineTheme.spaceForeground(task.space),
                            background: DaylineTheme.spaceBackground(task.space))
                }
            }
            if tasks.count > 5 { Text("+ \(tasks.count - 5) more") }
        }
        .padding(18)
        .frame(width: 620)
        .foregroundStyle(DaylineTheme.ink)
        .background(DaylineTheme.surface, in: RoundedRectangle(cornerRadius: 18))
    }
}
