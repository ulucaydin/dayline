import AppKit
import DaylineCore
import SwiftUI
import UniformTypeIdentifiers

struct SettingsView: View {
    @Bindable var store: DaylineStore
    @StateObject private var urlInput = StateBox("")
    @StateObject private var testStatus = StateBox("")
    @StateObject private var isTesting = StateBox(false)

    var body: some View {
        Form {
            Section("Dayline Server & Sync") {
                HStack {
                    TextField("https://your-host/dayline/", text: $urlInput.value)
                        .textFieldStyle(.roundedBorder)
                    Button(isTesting.value ? "Testing…" : "Save & Test") {
                        saveAndTestServer()
                    }
                    .disabled(isTesting.value)
                }

                HStack {
                    Text(store.syncStatus.message)
                        .font(.system(size: 12))
                        .foregroundStyle(DaylineTheme.muted)
                    Spacer()
                    Button("Sync now") { store.syncNow() }
                }

                if let owner = store.syncState.owner, !owner.isEmpty {
                    LabeledContent("Synced account", value: owner)
                }
                if !testStatus.value.isEmpty {
                    Text(testStatus.value)
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(testStatus.value.hasPrefix("Connected") ? DaylineTheme.green : DaylineTheme.overdue)
                }
            }

            Section("Voice & Capture") {
                Picker("Dictation provider", selection: Binding(
                    get: { store.voiceProvider },
                    set: { store.setVoiceProvider($0) }
                )) {
                    ForEach(VoiceCaptureProvider.allCases) { p in
                        Text(p.label).tag(p)
                    }
                }
                Text(store.voiceProvider.subtitle)
                    .font(.system(size: 11.5))
                    .foregroundStyle(DaylineTheme.muted)

                if store.voiceProvider.usesCloudAudio {
                    ProviderKeySettings(store: store, provider: store.voiceProvider)
                        .id(store.voiceProvider.rawValue + store.serverURL)
                }

                Toggle("Instant voice capture (⌥ Space)", isOn: Binding(
                    get: { store.globalHotkeyEnabled },
                    set: { store.setGlobalHotkeyEnabled($0) }
                ))
                Stepper("Stop & save after \(store.voiceLimit) min", value: $store.voiceLimit, in: 1...7)
            }

            Section("Next Up") {
                Stepper("Weekday start · \(store.workStart):00", value: $store.workStart, in: 0...(store.workEnd - 1))
                Stepper("Weekday end · \(store.workEnd):00", value: $store.workEnd, in: (store.workStart + 1)...24)
                Toggle("Fit tasks before calendar events", isOn: Binding(
                    get: { store.useBusyTimes }, set: store.setBusyTimes
                ))
                Text(store.calendarAccessDenied
                    ? "Allow calendar access in System Settings → Privacy & Security → Calendars."
                    : "Uses busy times from Mac Calendar locally. No events are changed.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Section("Focus Timer") {
                Picker("Default session length", selection: Binding(
                    get: { store.focusMinutes },
                    set: { store.setFocusMinutes($0) }
                )) {
                    ForEach([5, 10, 15, 25], id: \.self) { m in
                        Text("\(m) minutes").tag(m)
                    }
                }
            }

            Section("Google Calendar (Dayline-only)") {
                HStack {
                    VStack(alignment: .leading, spacing: 3) {
                        Text(store.gcalStatus.connected ? "Connected on server (auto-sync active)" : "Not connected on server")
                            .font(.system(size: 13, weight: .semibold))
                        if !store.gcalStatus.lastSummary.isEmpty {
                            Text("Last sync: \(store.gcalStatus.lastSummary)")
                                .font(.system(size: 11.5))
                                .foregroundStyle(DaylineTheme.muted)
                        }
                    }
                    Spacer()
                    Button(store.isGCalSyncing ? "Syncing…" : "Push & Sync now") {
                        store.triggerGCalSync()
                    }
                    .disabled(!store.gcalStatus.connected || store.isGCalSyncing)
                }
            }

            Section("Backup & Restore") {
                HStack(spacing: 10) {
                    Button("Export tasks JSON") { exportBackup() }
                    Button("Import tasks JSON") { importBackup() }
                }
            }
        }
        .formStyle(.grouped)
        .frame(width: 500, height: 470)
        .onExitCommand { NSApp.keyWindow?.performClose(nil) }
        .onAppear {
            urlInput.value = store.serverURL
            store.refreshRemoteMetadata()
        }
    }

    private func saveAndTestServer() {
        store.updateServerURL(urlInput.value)
        guard !store.serverURL.isEmpty else {
            testStatus.value = "Cleared server URL — running in local-only mode."
            return
        }
        isTesting.value = true
        testStatus.value = ""
        let target = store.serverURL
        Task {
            defer { isTesting.value = false }
            let api = DaylineAPIClient(baseURL: target)
            do {
                let ok = try await api.checkHealth()
                testStatus.value = ok ? "Connected! Server health OK." : "Server responded, but health check failed."
            } catch {
                testStatus.value = "Could not reach server: \(error.localizedDescription)"
            }
        }
    }

    private func exportBackup() {
        guard let data = store.exportBackupJSON() else { return }
        let panel = NSSavePanel()
        panel.nameFieldStringValue = "dayline-backup-\(store.today).json"
        panel.allowedContentTypes = [.json]
        if panel.runModal() == .OK, let url = panel.url {
            try? data.write(to: url, options: .atomic)
            store.showToast("Exported backup JSON")
        }
    }

    private func importBackup() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.json]
        panel.allowsMultipleSelection = false
        if panel.runModal() == .OK, let url = panel.url, let data = try? Data(contentsOf: url) {
            if let err = store.importBackupJSON(data) {
                testStatus.value = err
            }
        }
    }
}

private struct ProviderKeySettings: View {
    @Bindable var store: DaylineStore
    let provider: VoiceCaptureProvider
    @StateObject private var key = StateBox("")
    @StateObject private var saving = StateBox(false)
    @StateObject private var message = StateBox("")

    var body: some View {
        let status = store.captureAvailability
        let name = provider == .gemini ? "Gemini" : "OpenAI"
        let available = status.providers[provider.rawValue]
        let recent = store.speech.recentFailure(provider)
        let reason = provider.localReason(server: store.serverURL, available: available, recentFailure: recent)
        VStack(alignment: .leading, spacing: 6) {
            if let reason {
                let issue = reason == .missingKey ? "No \(name) API key." : reason.message(for: provider)
                Text(issue + " Using Apple Speech.").font(.caption)
                if recent != nil && available != false {
                    Button("Retry cloud on next capture") { store.speech.retryCloud(provider) }
                }
            } else if available == true {
                Text(status.personalKeys[provider.rawValue] == true ? "\(name) API key saved" : "Using server \(name) key")
                    .font(.caption)
            } else {
                HStack {
                    Text("\(name) key status unknown").font(.caption)
                    Button("Check again") { store.refreshCaptureAvailability() }
                }
            }

            if status.canSaveKeys, let url = URL(string: store.serverURL), url.scheme == "https", let host = url.host {
                HStack {
                    SecureField(available == true ? "Replace \(name) API key" : "\(name) API key", text: $key.value)
                        .textFieldStyle(.roundedBorder)
                        .disabled(saving.value)
                    Button(saving.value ? "Saving…" : "Save key", action: save)
                        .disabled(key.value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || saving.value)
                }
                Text("Stored encrypted on \(host)").font(.caption).foregroundStyle(.secondary)
            }
            if !message.value.isEmpty { Text(message.value).font(.caption).foregroundStyle(.red) }
        }
        .onDisappear { key.value = "" }
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.willCloseNotification)) { note in
            if (note.object as? NSWindow)?.title == "Dayline Settings" { key.value = "" }
        }
    }

    private func save() {
        let target = store.serverURL
        let input = key.value
        key.value = ""
        message.value = ""
        saving.value = true
        Task {
            defer { saving.value = false }
            do {
                let status = try await DaylineAPIClient(baseURL: target).saveCaptureKey(input, provider: provider)
                guard store.serverURL == target else { return }
                store.setCaptureAvailability(status)
                store.speech.retryCloud(provider)
            } catch {
                message.value = "Couldn’t save the key. Check the key and your server connection."
            }
        }
    }
}
