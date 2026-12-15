import AppKit
import DaylineCore
import SwiftUI

private final class FloatingCapturePanel: NSPanel {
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

    func toggle() {
        if let panel, panel.isVisible {
            hide()
        } else {
            show()
        }
    }

    func show() {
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
            self.panel = created
        }

        guard let panel else { return }
        let content = QuickCapturePanelView(store: store, onClose: { [weak self] in self?.hide() })
        let hosting = NSHostingView(rootView: content)
        hosting.frame = NSRect(x: 0, y: 0, width: 620, height: 150)
        panel.contentView = hosting

        if let screen = NSScreen.main ?? NSScreen.screens.first {
            let vis = screen.visibleFrame
            let x = vis.midX - 310
            let y = vis.maxY - 250
            panel.setFrameOrigin(NSPoint(x: x, y: y))
        }

        NSApp.activate(ignoringOtherApps: true)
        panel.makeKeyAndOrderFront(nil)
    }

    func hide() {
        if store.speech.isListening { store.speech.stop() }
        panel?.orderOut(nil)
    }

    func windowDidResignKey(_ notification: Notification) {
        hide()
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
