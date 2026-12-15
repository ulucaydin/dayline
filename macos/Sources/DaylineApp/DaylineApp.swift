import AppKit
import DaylineCore
import SwiftUI

@main
struct DaylineMacApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate

    var body: some Scene {
        WindowGroup(id: "main") {
            MainWindowView(
                store: appDelegate.store,
                openSettings: { appDelegate.openSettingsWindow() },
                openQuickCapture: { appDelegate.quickCapture.toggle() }
            )
            .frame(minWidth: 780, minHeight: 580)
        }
        .defaultSize(width: 1120, height: 760)
        .commands {
            CommandGroup(replacing: .newItem) {
                Button("Quick Capture") {
                    appDelegate.quickCapture.show()
                }
                .keyboardShortcut("n", modifiers: .command)
            }
            CommandGroup(replacing: .undoRedo) {
                Button("Undo") {
                    appDelegate.store.undo()
                }
                .keyboardShortcut("z", modifiers: .command)
                .disabled(!appDelegate.store.canUndo)
            }
            CommandMenu("Navigate") {
                Button("Today") { appDelegate.store.activeView = .today }
                    .keyboardShortcut("1", modifiers: .command)
                Button("Inbox") { appDelegate.store.activeView = .inbox }
                    .keyboardShortcut("2", modifiers: .command)
                Button("Calendar") { appDelegate.store.activeView = .calendar }
                    .keyboardShortcut("3", modifiers: .command)
                Button("Upcoming") { appDelegate.store.activeView = .upcoming }
                    .keyboardShortcut("4", modifiers: .command)
                Button("Completed") { appDelegate.store.activeView = .completed }
                    .keyboardShortcut("5", modifiers: .command)
                Divider()
                Button("Search Tasks") { appDelegate.store.isSearchOpen = true }
                    .keyboardShortcut("k", modifiers: .command)
                Button("Sync Now") { appDelegate.store.syncNow() }
                    .keyboardShortcut("r", modifiers: .command)
            }
        }

        Settings {
            SettingsView(store: appDelegate.store)
        }
    }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    let store = DaylineStore()
    lazy var quickCapture = QuickCapturePanelController(store: store)
    private var menuBar: MenuBarController?
    private let hotkey = GlobalHotkeyManager()
    private var settingsWindow: NSWindow?
    private var keyMonitor: Any?

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.regular)

        store.openVoice = { [weak self] space, due, plan in
            self?.quickCapture.listen(space: space, due: due, plan: plan)
        }
        menuBar = MenuBarController(
            store: store,
            openMainWindow: { [weak self] in self?.bringMainWindowToFront() },
            openQuickCapture: { [weak self] in self?.quickCapture.toggle() }
        )

        store.onMenuBarNeedsRefresh = { [weak self] in
            self?.menuBar?.refreshTitle()
        }
        store.onHotkeyPreferenceChanged = { [weak self] enabled in
            self?.configureHotkey(enabled: enabled)
        }
        configureHotkey(enabled: store.globalHotkeyEnabled)

        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            self?.handleSpace(event) == true ? nil : event
        }

        NotificationCenter.default.addObserver(
            forName: NSApplication.didBecomeActiveNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.store.refreshSchedule()
                self?.store.syncNow()
            }
        }
    }

    private func handleSpace(_ event: NSEvent) -> Bool {
        guard event.keyCode == 49,
              event.modifierFlags.intersection([.command, .control, .option, .shift]).isEmpty,
              let window = event.window, window.isKeyWindow, window != settingsWindow,
              !(window.firstResponder is NSText), !(window.firstResponder is NSControl),
              !store.isSearchOpen, store.editingTask == nil else { return false }
        if store.isFocusSheetOpen, window.sheetParent != nil {
            if !event.isARepeat { store.toggleFocusTimer() }
            return true
        }
        guard window.canBecomeMain, window.attachedSheet == nil else { return false }
        let selected = store.openTasks.first { $0.id == store.selectedTaskID }
        guard let task = selected ?? store.focusedTask ?? (store.activeView == .today ? store.nextUpTask : nil)
        else { return false }
        if !event.isARepeat { store.focusFromKeyboard(task) }
        return true
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        // Keep Menu Bar companion & global Option+Space hotkey alive when main window closes
        false
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        if !flag {
            bringMainWindowToFront()
        }
        return true
    }

    private func configureHotkey(enabled: Bool) {
        if enabled {
            hotkey.register { [weak self] in
                self?.quickCapture.toggle()
            }
        } else {
            hotkey.unregister()
        }
    }

    func bringMainWindowToFront() {
        NSApp.activate(ignoringOtherApps: true)
        if let existing = NSApp.windows.first(where: { $0.canBecomeMain && $0 != settingsWindow }) {
            existing.makeKeyAndOrderFront(nil)
        } else {
            NSApp.sendAction(#selector(NSResponder.newWindowForTab(_:)), to: nil, from: nil)
        }
    }

    func openSettingsWindow() {
        NSApp.activate(ignoringOtherApps: true)
        if let win = settingsWindow {
            win.makeKeyAndOrderFront(nil)
            return
        }
        let win = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 520, height: 490),
            styleMask: [.titled, .closable],
            backing: .buffered,
            defer: false
        )
        win.title = "Dayline Settings"
        win.isReleasedWhenClosed = false
        win.center()
        win.contentViewController = NSHostingController(rootView: SettingsView(store: store))
        self.settingsWindow = win
        win.makeKeyAndOrderFront(nil)
    }
}
