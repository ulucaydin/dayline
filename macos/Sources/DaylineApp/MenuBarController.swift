import AppKit
import DaylineCore
import SwiftUI

@MainActor
final class MenuBarController: NSObject {
    private var statusItem: NSStatusItem
    private var popover: NSPopover
    private let store: DaylineStore
    private let openMainWindow: () -> Void
    private let openQuickCapture: () -> Void

    init(store: DaylineStore, openMainWindow: @escaping () -> Void, openQuickCapture: @escaping () -> Void) {
        self.store = store
        self.openMainWindow = openMainWindow
        self.openQuickCapture = openQuickCapture
        self.statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        self.popover = NSPopover()
        super.init()

        popover.behavior = .transient
        popover.contentSize = NSSize(width: 356, height: 420)
        popover.contentViewController = NSHostingController(
            rootView: MenuBarPopoverView(
                store: store,
                openMainWindow: { [weak self] in
                    self?.popover.performClose(nil)
                    openMainWindow()
                },
                openQuickCapture: { [weak self] in
                    self?.popover.performClose(nil)
                    openQuickCapture()
                }
            )
        )

        if let button = statusItem.button {
            button.target = self
            button.action = #selector(togglePopover(_:))
            button.imagePosition = .imageLeading
        }
        refreshTitle()
    }

    func refreshTitle() {
        guard let button = statusItem.button else { return }
        if let session = store.focusSession {
            let rem = session.currentRemaining(now: store.timerTick)
            let img = NSImage(systemSymbolName: "timer", accessibilityDescription: "Dayline Focus")
            img?.isTemplate = true
            button.image = img
            button.title = " \(DateHelpers.formatCountdown(rem))"
        } else {
            let img = NSImage(systemSymbolName: "sunrise.fill", accessibilityDescription: "Dayline")
            img?.isTemplate = true
            button.image = img
            let count = store.todayOpenTasks.count
            button.title = count > 0 ? " \(count)" : ""
        }
    }

    @objc private func togglePopover(_ sender: AnyObject?) {
        guard let button = statusItem.button else { return }
        if popover.isShown {
            popover.performClose(sender)
        } else {
            store.syncNow()
            popover.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
            popover.contentViewController?.view.window?.makeKey()
        }
    }
}

private struct MenuBarPopoverView: View {
    @Bindable var store: DaylineStore
    var openMainWindow: () -> Void
    var openQuickCapture: () -> Void

    @StateObject private var quickText = StateBox("")

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                HStack(spacing: 6) {
                    Image(systemName: "sunrise.fill")
                        .foregroundStyle(DaylineTheme.green)
                    Text("Dayline")
                        .font(.system(size: 14, weight: .bold))
                        .foregroundStyle(DaylineTheme.ink)
                }
                Spacer()
                Button(action: { store.syncNow() }) {
                    Image(systemName: "arrow.clockwise")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(DaylineTheme.muted)
                }
                .buttonStyle(.plain)
                .help("Sync now")

                Button("Open app", action: openMainWindow)
                    .buttonStyle(SecondaryActionButtonStyle(compact: true))
            }

            // Mini quick capture
            HStack(spacing: 6) {
                TextField("Quick capture… (e.g. Call Alex 3pm #work)", text: $quickText.value)
                    .textFieldStyle(.plain)
                    .font(.system(size: 13))
                    .onSubmit(submitQuick)
                if !quickText.value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    Button("Add", action: submitQuick)
                        .buttonStyle(PrimaryActionButtonStyle(compact: true))
                }
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 8)
            .background(DaylineTheme.canvas, in: RoundedRectangle(cornerRadius: 9))
            .overlay(RoundedRectangle(cornerRadius: 9).stroke(DaylineTheme.lineStrong, lineWidth: 1))

            // Active Focus or Next Up
            if let session = store.focusSession, let task = store.focusedTask {
                VStack(alignment: .leading, spacing: 8) {
                    HStack {
                        Label("IN FOCUS", systemImage: "timer")
                            .font(.system(size: 10.5, weight: .bold))
                            .foregroundStyle(DaylineTheme.green)
                        Spacer()
                        Text(DateHelpers.formatCountdown(session.currentRemaining(now: store.timerTick)))
                            .font(.system(size: 18, weight: .bold, design: .rounded))
                            .monospacedDigit()
                            .foregroundStyle(DaylineTheme.green)
                    }
                    Text(task.title)
                        .font(.system(size: 13.5, weight: .bold))
                        .foregroundStyle(DaylineTheme.ink)
                        .lineLimit(2)
                    HStack(spacing: 6) {
                        Button(session.isRunning ? "Pause" : "Resume") { store.toggleFocusTimer() }
                            .buttonStyle(SecondaryActionButtonStyle(compact: true))
                        Button("+5m") { store.extendFocus(minutes: 5) }
                            .buttonStyle(SecondaryActionButtonStyle(compact: true))
                        Spacer()
                        Button("Done") { store.toggleComplete(task.id) }
                            .buttonStyle(PrimaryActionButtonStyle(compact: true))
                    }
                }
                .padding(11)
                .background(DaylineTheme.greenSoft, in: RoundedRectangle(cornerRadius: 11))
            } else if let nextUp = store.nextUpTask {
                VStack(alignment: .leading, spacing: 7) {
                    Text("NEXT UP")
                        .font(.system(size: 10, weight: .bold))
                        .foregroundStyle(DaylineTheme.green)
                    Text(nextUp.title)
                        .font(.system(size: 13.5, weight: .bold))
                        .foregroundStyle(DaylineTheme.ink)
                        .lineLimit(2)
                    HStack(spacing: 6) {
                        Button(action: { store.startFocus(for: nextUp) }) {
                            Label("Focus", systemImage: "play.fill")
                        }
                        .buttonStyle(PrimaryActionButtonStyle(compact: true))

                        Button("Done") { store.toggleComplete(nextUp.id) }
                            .buttonStyle(SecondaryActionButtonStyle(compact: true))

                        Button("Tmrw") { store.deferToTomorrow(nextUp.id) }
                            .buttonStyle(SecondaryActionButtonStyle(compact: true))
                    }
                }
                .padding(11)
                .background(DaylineTheme.greenSoft, in: RoundedRectangle(cornerRadius: 11))
            }

            // Today list preview
            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Text("Today")
                        .font(.system(size: 12, weight: .bold))
                        .foregroundStyle(DaylineTheme.mutedStrong)
                    Text("\(store.todayOpenTasks.count)")
                        .font(.system(size: 10.5, weight: .bold))
                        .foregroundStyle(DaylineTheme.muted)
                    Spacer()
                    if store.inboxCount > 0 {
                        Text("\(store.inboxCount) in Inbox")
                            .font(.system(size: 11))
                            .foregroundStyle(DaylineTheme.muted)
                    }
                }

                if store.todayOpenTasks.isEmpty {
                    Text("All clear for today.")
                        .font(.system(size: 12.5))
                        .foregroundStyle(DaylineTheme.muted)
                        .padding(.vertical, 8)
                } else {
                    ForEach(store.todayOpenTasks.prefix(4)) { task in
                        HStack(spacing: 8) {
                            Button(action: { store.toggleComplete(task.id) }) {
                                Image(systemName: "circle")
                                    .font(.system(size: 14))
                                    .foregroundStyle(DaylineTheme.lineStrong)
                            }
                            .buttonStyle(.plain)

                            Text(task.title)
                                .font(.system(size: 12.5, weight: .medium))
                                .foregroundStyle(DaylineTheme.ink)
                                .lineLimit(1)
                            Spacer()
                            if !task.dueTime.isEmpty {
                                Text(DateHelpers.dueTimeText(task.dueTime, compact: true))
                                    .font(.system(size: 11, weight: .semibold))
                                    .foregroundStyle(DaylineTheme.warm)
                            }
                        }
                        .padding(.vertical, 3)
                    }
                }
            }

            Spacer(minLength: 0)
            Divider()

            HStack {
                Text(store.syncStatus == .synced ? "Synced" : store.syncStatus.rawValue.capitalized)
                    .font(.system(size: 11))
                    .foregroundStyle(DaylineTheme.muted)
                Spacer()
                Button("Floating Capture (⌥Space)", action: openQuickCapture)
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundStyle(DaylineTheme.green)
                    .buttonStyle(.plain)
                Button("Quit") { NSApp.terminate(nil) }
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundStyle(DaylineTheme.muted)
                    .buttonStyle(.plain)
            }
        }
        .padding(14)
        .frame(width: 356)
        .background(DaylineTheme.surface)
    }

    private func submitQuick() {
        if store.addFromCapture(quickText.value, defaultSpace: .inbox) != nil {
            quickText.value = ""
        }
    }
}
