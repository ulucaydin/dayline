import Foundation

public struct SyncMutation: Codable, Equatable, Sendable {
    public var id: String
    public var key: String
    public var base: Int
    public var before: DaylineTask?
    public var after: DaylineTask?
    public var undoOf: String?

    public init(
        id: String,
        key: String = UUID().uuidString.lowercased(),
        base: Int,
        before: DaylineTask?,
        after: DaylineTask?,
        undoOf: String? = nil
    ) {
        self.id = id
        self.key = key
        self.base = base
        self.before = before
        self.after = after
        self.undoOf = undoOf
    }
}

public struct SyncState: Codable, Equatable, Sendable {
    public var owner: String?
    public var cursor: Int
    public var versions: [String: Int]
    public var pending: [SyncMutation]

    public init(owner: String? = nil, cursor: Int = 0, versions: [String: Int] = [:], pending: [SyncMutation] = []) {
        self.owner = owner
        self.cursor = cursor
        self.versions = versions
        self.pending = pending
    }
}

public struct SyncWireChange: Codable, Equatable, Sendable {
    public var id: String
    public var key: String
    public var base: Int
    public var task: DaylineTask?

    enum CodingKeys: String, CodingKey {
        case id, key, base, task
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(id, forKey: .id)
        try c.encode(key, forKey: .key)
        try c.encode(base, forKey: .base)
        try c.encode(task, forKey: .task) // explicitly encodes null for tombstone deletes
    }
}

public struct SyncRequestBody: Codable, Equatable, Sendable {
    public var owner: String?
    public var cursor: Int
    public var changes: [SyncWireChange]

    enum CodingKeys: String, CodingKey {
        case owner, cursor, changes
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(owner, forKey: .owner)
        try c.encode(cursor, forKey: .cursor)
        try c.encode(changes, forKey: .changes)
    }
}

public struct SyncRecord: Codable, Equatable, Sendable {
    public var id: String
    public var revision: Int
    public var key: String
    public var task: DaylineTask?
}

public struct SyncResponse: Codable, Equatable, Sendable {
    public var owner: String
    public var records: [SyncRecord]
    public var written: [SyncRecord]
    public var cursor: Int
    public var more: Bool
}

public enum SyncStatusKind: String, Sendable {
    case local
    case connecting
    case synced
    case offline
    case retry
    case account

    public var message: String {
        switch self {
        case .local: return "Saved on this Mac (configure server URL in Settings to sync)."
        case .connecting: return "Syncing tasks…"
        case .synced: return "Synced with Dayline server."
        case .offline: return "Offline — edits queued and will sync on reconnect."
        case .retry: return "Server unreachable — retrying automatically."
        case .account: return "Signed-in account changed on server."
        }
    }
}

public enum SyncEngine {
    public static let batchSize = 24

    public static func newSyncState(tasks: [DaylineTask]) -> SyncState {
        let pending = tasks.filter { !$0.sample }.map {
            SyncMutation(id: $0.id, base: 0, before: nil, after: $0)
        }
        return SyncState(owner: nil, cursor: 0, versions: [:], pending: pending)
    }

    public static func trackTaskChanges(
        previousTasks: [DaylineTask],
        nextTasks: [DaylineTask],
        currentSync: SyncState
    ) -> SyncState {
        let prevMap = Dictionary(uniqueKeysWithValues: previousTasks.filter { !$0.sample }.map { ($0.id, $0) })
        let nextMap = Dictionary(uniqueKeysWithValues: nextTasks.filter { !$0.sample }.map { ($0.id, $0) })
        var pendingMap = Dictionary(uniqueKeysWithValues: currentSync.pending.map { ($0.id, $0) })
        var orderedIds = currentSync.pending.map(\.id)
        var changed = false

        for id in Set(prevMap.keys).union(nextMap.keys) {
            let before = prevMap[id]
            let after = nextMap[id]
            if before == after { continue }
            let queued = pendingMap[id]
            let undoOf: String?
            if after != nil, let queued {
                undoOf = queued.after != nil ? queued.undoOf : queued.key
            } else {
                undoOf = nil
            }
            let base = queued?.base ?? currentSync.versions[id] ?? 0
            let originBefore = queued != nil ? queued?.before : before
            if pendingMap[id] == nil { orderedIds.append(id) }
            pendingMap[id] = SyncMutation(id: id, base: base, before: originBefore, after: after, undoOf: undoOf)
            changed = true
        }

        guard changed else { return currentSync }
        var updated = currentSync
        updated.pending = orderedIds.compactMap { pendingMap[$0] }
        return updated
    }

    public static func makeRequest(sync: SyncState) -> (mutations: [SyncMutation], body: SyncRequestBody) {
        let mutations = sync.owner != nil ? Array(sync.pending.prefix(batchSize)) : []
        let changes = mutations.map { SyncWireChange(id: $0.id, key: $0.key, base: $0.base, task: $0.after) }
        return (mutations, SyncRequestBody(owner: sync.owner, cursor: sync.cursor, changes: changes))
    }

    public static func mergeCheckedSteps(base: [TaskStep], local: [TaskStep], remote: [TaskStep]) -> [TaskStep] {
        let original = Dictionary(uniqueKeysWithValues: base.map { ($0.id, $0) })
        let edits = Dictionary(uniqueKeysWithValues: local.map { ($0.id, $0) })
        return remote.map { step in
            if let b = original[step.id], let a = edits[step.id], b.done != a.done, step.done == b.done {
                var copy = step
                copy.done = a.done
                return copy
            }
            return step
        }
    }

    public static func rebaseTask(
        base: DaylineTask?,
        local: DaylineTask?,
        remote: DaylineTask?,
        allowRestore: Bool,
        ownChange: Bool
    ) -> DaylineTask? {
        guard let local else { return nil }
        guard let remote else { return allowRestore ? local : nil }
        guard let base else { return local.updatedAt > remote.updatedAt ? local : remote }

        var merged = remote
        if local.title != base.title && (ownChange || remote.title == base.title) { merged.title = local.title }
        if local.space != base.space && (ownChange || remote.space == base.space) { merged.space = local.space }
        if local.due != base.due && (ownChange || remote.due == base.due) { merged.due = local.due }
        if local.dueTime != base.dueTime && (ownChange || remote.dueTime == base.dueTime) { merged.dueTime = local.dueTime }
        if local.plan != base.plan && (ownChange || remote.plan == base.plan) { merged.plan = local.plan }
        if local.priority != base.priority && (ownChange || remote.priority == base.priority) { merged.priority = local.priority }
        if local.minutes != base.minutes && (ownChange || remote.minutes == base.minutes) { merged.minutes = local.minutes }
        if local.notes != base.notes && (ownChange || remote.notes == base.notes) { merged.notes = local.notes }
        if local.completedAt != base.completedAt && (ownChange || remote.completedAt == base.completedAt) { merged.completedAt = local.completedAt }
        if local.steps != base.steps {
            if ownChange || remote.steps == base.steps {
                merged.steps = local.steps
            } else {
                merged.steps = mergeCheckedSteps(base: base.steps, local: local.steps, remote: remote.steps)
            }
        }

        if merged == remote { return remote }
        merged.updatedAt = max(local.updatedAt, remote.updatedAt + 1)
        return merged
    }

    public static func applySyncResponse(
        currentTasks: [DaylineTask],
        currentSync: SyncState,
        sent: [SyncMutation],
        response: SyncResponse
    ) -> (tasks: [DaylineTask], sync: SyncState, changed: Bool) {
        if let existingOwner = currentSync.owner, existingOwner != response.owner {
            return (currentTasks, currentSync, false)
        }

        let cursor = max(currentSync.cursor, response.cursor)
        var versions = currentSync.versions
        var pendingMap = Dictionary(uniqueKeysWithValues: currentSync.pending.map { ($0.id, $0) })
        let inFlight = Dictionary(uniqueKeysWithValues: sent.map { ($0.id, $0) })
        var taskMap = Dictionary(uniqueKeysWithValues: currentTasks.map { ($0.id, $0) })
        var changed = currentSync.owner != response.owner || cursor != currentSync.cursor

        var latestRecords: [String: SyncRecord] = [:]
        for rec in response.records + response.written {
            if rec.revision > (latestRecords[rec.id]?.revision ?? 0) {
                latestRecords[rec.id] = rec
            }
        }

        for record in latestRecords.values {
            if record.revision <= (versions[record.id] ?? 0) { continue }
            versions[record.id] = record.revision
            changed = true

            let dirty = pendingMap[record.id]
            var visible = record.task
            if let dirty, dirty.key != record.key {
                let flight = inFlight[record.id]
                let ownChange = flight?.key == record.key
                let base = ownChange ? flight?.after : dirty.before
                visible = rebaseTask(
                    base: base,
                    local: dirty.after,
                    remote: record.task,
                    allowRestore: dirty.undoOf == record.key,
                    ownChange: ownChange
                )
            }

            if visible == record.task {
                pendingMap.removeValue(forKey: record.id)
            } else {
                pendingMap[record.id] = SyncMutation(
                    id: record.id,
                    base: record.revision,
                    before: record.task,
                    after: visible
                )
            }

            if let visible {
                taskMap[record.id] = visible
            } else {
                taskMap.removeValue(forKey: record.id)
            }
        }

        guard changed else { return (currentTasks, currentSync, false) }
        let nextSync = SyncState(
            owner: response.owner,
            cursor: cursor,
            versions: versions,
            pending: Array(pendingMap.values)
        )
        return (Array(taskMap.values), nextSync, true)
    }
}

public enum ServerConfigLoader {
    private static let userDefaultsKey = "dayline.serverURL"

    public static func savedServerURL() -> String {
        if let saved = UserDefaults.standard.string(forKey: userDefaultsKey), !saved.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return normalizeBaseURL(saved)
        }
        if let env = ProcessInfo.processInfo.environment["DAYLINE_SERVER_URL"], !env.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return normalizeBaseURL(env)
        }
        let configFile = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent(".config/dayline/macos.env")
        if let text = try? String(contentsOf: configFile, encoding: .utf8) {
            for raw in text.components(separatedBy: .newlines) {
                let line = raw.trimmingCharacters(in: .whitespacesAndNewlines)
                if line.isEmpty || line.hasPrefix("#") || !line.contains("=") { continue }
                let parts = line.split(separator: "=", maxSplits: 1)
                let key = parts[0].trimmingCharacters(in: .whitespacesAndNewlines)
                var val = parts[1].trimmingCharacters(in: .whitespacesAndNewlines)
                if val.count >= 2 && ((val.hasPrefix("\"") && val.hasSuffix("\"")) || (val.hasPrefix("'") && val.hasSuffix("'"))) {
                    val = String(val.dropFirst().dropLast())
                }
                if key == "DAYLINE_SERVER_URL" || key == "DAYLINE_LIVE_URL", !val.isEmpty {
                    return normalizeBaseURL(val)
                }
            }
        }
        return ""
    }

    public static func saveServerURL(_ raw: String) {
        let normalized = normalizeBaseURL(raw)
        UserDefaults.standard.set(normalized, forKey: userDefaultsKey)
    }

    public static func normalizeBaseURL(_ raw: String) -> String {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return "" }
        return trimmed.hasSuffix("/") ? trimmed : "\(trimmed)/"
    }
}

public enum LocalWorkspaceStore {
    public static var storageURL: URL {
        let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first!
        return appSupport.appendingPathComponent("Dayline/workspace.json")
    }

    public static func load(from url: URL = storageURL) -> WorkspaceSnapshot {
        guard let data = try? Data(contentsOf: url),
              let decoded = try? JSONDecoder().decode(WorkspaceSnapshot.self, from: data)
        else {
            return WorkspaceSnapshot()
        }
        return decoded
    }

    public static func save(_ snapshot: WorkspaceSnapshot, to url: URL = storageURL) {
        do {
            let dir = url.deletingLastPathComponent()
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.sortedKeys]
            let data = try encoder.encode(snapshot)
            try data.write(to: url, options: .atomic)
            try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
        } catch {
            // Silently preserve in-memory state if disk write fails transiently
        }
    }
}

public enum DaylineAPIError: Error, LocalizedError, Sendable {
    case notConfigured
    case invalidURL
    case unauthorized
    case notFound
    case serverError(Int, String)
    case invalidResponse

    public var errorDescription: String? {
        switch self {
        case .notConfigured: return "Configure your Dayline server URL in Settings."
        case .invalidURL: return "Invalid Dayline server URL."
        case .unauthorized: return "Account mismatch or unauthorized."
        case .notFound: return "Dayline API endpoint not found on this host."
        case .serverError(let code, let msg): return msg.isEmpty ? "Server error (\(code))." : msg
        case .invalidResponse: return "Unexpected server response."
        }
    }
}

// Never follow a redirect with a provider key or recording in the request body.
private final class NoCaptureRedirects: NSObject, URLSessionTaskDelegate {
    func urlSession(_ session: URLSession, task: URLSessionTask,
                    willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest) async -> URLRequest? { nil }
}

public struct DaylineAPIClient: Sendable {
    public let baseURL: String
    private let session: URLSession

    public init(baseURL: String, session: URLSession = .shared) {
        self.baseURL = ServerConfigLoader.normalizeBaseURL(baseURL)
        self.session = session
    }

    private func endpoint(_ relative: String) throws -> URL {
        guard !baseURL.isEmpty, let root = URL(string: baseURL),
              let url = URL(string: relative, relativeTo: root)
        else {
            throw baseURL.isEmpty ? DaylineAPIError.notConfigured : DaylineAPIError.invalidURL
        }
        return url
    }

    public func checkHealth() async throws -> Bool {
        var req = URLRequest(url: try endpoint("api/health"))
        req.timeoutInterval = 6
        req.cachePolicy = .reloadIgnoringLocalCacheData
        let (data, resp) = try await session.data(for: req)
        guard let http = resp as? HTTPURLResponse, http.statusCode == 200 else { return false }
        if let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
            return (json["ok"] as? Bool) == true
        }
        return false
    }

    public func syncTasks(body: SyncRequestBody) async throws -> SyncResponse {
        var req = URLRequest(url: try endpoint("api/task-sync"))
        req.httpMethod = "POST"
        req.timeoutInterval = 8
        req.cachePolicy = .reloadIgnoringLocalCacheData
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.setValue(TimeZone.current.identifier, forHTTPHeaderField: "X-Dayline-Timezone")
        req.httpBody = try JSONEncoder().encode(body)

        let (data, resp) = try await session.data(for: req)
        guard let http = resp as? HTTPURLResponse else { throw DaylineAPIError.invalidResponse }
        if http.statusCode == 401 || http.statusCode == 403 || http.statusCode == 409 {
            throw DaylineAPIError.unauthorized
        }
        if http.statusCode == 404 || http.statusCode == 405 {
            throw DaylineAPIError.notFound
        }
        guard (200...299).contains(http.statusCode) else {
            let msg = (try? JSONSerialization.jsonObject(with: data) as? [String: Any])?["error"] as? String ?? ""
            throw DaylineAPIError.serverError(http.statusCode, msg)
        }
        return try JSONDecoder().decode(SyncResponse.self, from: data)
    }

    public func fetchGCalStatus() async throws -> GCalStatus {
        var req = URLRequest(url: try endpoint("api/gcal/status"))
        req.timeoutInterval = 8
        req.cachePolicy = .reloadIgnoringLocalCacheData
        let (data, resp) = try await session.data(for: req)
        guard let http = resp as? HTTPURLResponse, (200...299).contains(http.statusCode) else {
            throw DaylineAPIError.invalidResponse
        }
        return try JSONDecoder().decode(GCalStatus.self, from: data)
    }

    public func triggerGCalSync() async throws -> GCalSyncResult {
        var req = URLRequest(url: try endpoint("api/gcal/sync"))
        req.httpMethod = "POST"
        req.timeoutInterval = 20
        req.cachePolicy = .reloadIgnoringLocalCacheData
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.httpBody = try JSONSerialization.data(withJSONObject: ["timeZone": TimeZone.current.identifier])
        let (data, resp) = try await session.data(for: req)
        guard let http = resp as? HTTPURLResponse else { throw DaylineAPIError.invalidResponse }
        guard (200...299).contains(http.statusCode) else {
            let msg = (try? JSONSerialization.jsonObject(with: data) as? [String: Any])?["error"] as? String ?? ""
            throw DaylineAPIError.serverError(http.statusCode, msg)
        }
        return try JSONDecoder().decode(GCalSyncResult.self, from: data)
    }

    public func fetchDictationAvailability() async throws -> CaptureAvailability {
        var req = URLRequest(url: try endpoint("api/dictation"))
        req.timeoutInterval = 6
        req.cachePolicy = .reloadIgnoringLocalCacheData
        let (data, resp) = try await session.data(for: req)
        guard let http = resp as? HTTPURLResponse, (200...299).contains(http.statusCode) else {
            throw DaylineAPIError.invalidResponse
        }
        return try JSONDecoder().decode(CaptureAvailability.self, from: data)
    }

    public func saveCaptureKey(_ key: String, provider: VoiceCaptureProvider) async throws -> CaptureAvailability {
        let url = try endpoint("api/capture-keys")
        guard url.scheme?.lowercased() == "https", url.host != nil, url.user == nil, url.password == nil,
              provider == .openai || provider == .gemini else { throw DaylineAPIError.invalidURL }
        let trimmed = key.trimmingCharacters(in: .whitespacesAndNewlines)
        guard (16...512).contains(trimmed.utf8.count), trimmed.utf8.allSatisfy({ (33...126).contains($0) }) else {
            throw DaylineAPIError.serverError(400, "Enter a valid provider API key.")
        }
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.timeoutInterval = 10
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONEncoder().encode(["provider": provider.rawValue, "key": trimmed])
        let (data, response) = try await session.data(for: request, delegate: NoCaptureRedirects())
        guard let http = response as? HTTPURLResponse, http.statusCode == 200,
              let status = try? JSONDecoder().decode(CaptureAvailability.self, from: data),
              status.personalKeys[provider.rawValue] == true else {
            throw DaylineAPIError.serverError(400, "The server couldn’t save this key. Check the key and connection.")
        }
        return status
    }

    public func transcribeAudio(wavData: Data, provider: VoiceCaptureProvider) async throws -> VoiceResult {
        var req = URLRequest(url: try endpoint("api/dictation?provider=\(provider.rawValue)"))
        req.httpMethod = "POST"
        let boundary = UUID().uuidString
        req.timeoutInterval = wavData.count > 960_044 ? 75 : 18
        req.cachePolicy = .reloadIgnoringLocalCacheData
        req.setValue("multipart/form-data; boundary=\(boundary)", forHTTPHeaderField: "Content-Type")
        var body = Data()
        for (key, value) in [("mode", "voice"), ("selected", "false"), ("date", DateHelpers.localDate())] {
            body.append(contentsOf: "--\(boundary)\r\nContent-Disposition: form-data; name=\"\(key)\"\r\n\r\n\(value)\r\n".utf8)
        }
        body.append(contentsOf: "--\(boundary)\r\nContent-Disposition: form-data; name=\"audio\"; filename=\"capture.wav\"\r\nContent-Type: audio/wav\r\n\r\n".utf8)
        body.append(wavData)
        body.append(contentsOf: "\r\n--\(boundary)--\r\n".utf8)
        req.httpBody = body
        let (data, resp) = try await session.data(for: req, delegate: NoCaptureRedirects())
        guard let http = resp as? HTTPURLResponse, (200...299).contains(http.statusCode) else {
            let code = (try? JSONSerialization.jsonObject(with: data) as? [String: Any])?["code"] as? String
            throw VoiceProblem(code: code, status: (resp as? HTTPURLResponse)?.statusCode)
        }
        return try JSONDecoder().decode(VoiceResult.self, from: data)
    }

    public func cleanupTranscript(text: String) async throws -> String {
        var req = URLRequest(url: try endpoint("api/dictation?provider=opus"))
        req.httpMethod = "POST"
        req.timeoutInterval = 15
        req.cachePolicy = .reloadIgnoringLocalCacheData
        req.setValue("text/plain; charset=utf-8", forHTTPHeaderField: "Content-Type")
        req.httpBody = Data(text.utf8)
        let (data, resp) = try await session.data(for: req)
        guard let http = resp as? HTTPURLResponse, (200...299).contains(http.statusCode) else {
            return text
        }
        let obj = try JSONSerialization.jsonObject(with: data) as? [String: Any]
        return (obj?["text"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? text
    }
}

public enum CalendarExporter {
    public static func buildICS(tasks: [DaylineTask], keepCompleted: Bool = false) -> String {
        let nowStamp = formatUTCStamp(Date())
        var lines = [
            "BEGIN:VCALENDAR",
            "VERSION:2.0",
            "PRODID:-//Dayline//macOS App//EN",
            "CALSCALE:GREGORIAN",
            "X-WR-CALNAME:Dayline Tasks",
        ]

        for task in tasks where !task.sample {
            if !keepCompleted && task.isCompleted { continue }
            let day = !task.due.isEmpty ? task.due : task.plan
            guard !day.isEmpty else { continue }
            let compactDay = day.replacingOccurrences(of: "-", with: "")
            let summary = escapeICS(task.isCompleted ? "✓ \(task.title)" : task.title)
            var descParts = ["Space: \(task.space.label)"]
            if task.priority != .normal { descParts.append("Priority: \(task.priority.label)") }
            if let m = task.minutes { descParts.append("Estimate: \(m)m") }
            if !task.dueTime.isEmpty && !DateHelpers.isClockTime(task.dueTime) {
                descParts.append("Time window: \(DateHelpers.dueTimeText(task.dueTime))")
            }
            if !task.notes.isEmpty { descParts.append(task.notes) }

            lines.append("BEGIN:VEVENT")
            lines.append("UID:dayline-\(task.id)@dayline.app")
            lines.append("DTSTAMP:\(nowStamp)")
            if DateHelpers.isClockTime(task.dueTime) {
                let parts = task.dueTime.split(separator: ":")
                let sh = Int(parts[0]) ?? 9
                let sm = Int(parts[1]) ?? 0
                let dur = task.minutes ?? 30
                let endTotal = sh * 60 + sm + dur
                let endDayOffset = endTotal / 1440
                let endRem = endTotal % 1440
                let endDay = DateHelpers.daysFrom(day, offset: endDayOffset).replacingOccurrences(of: "-", with: "")
                lines.append(String(format: "DTSTART:%@T%02d%02d00", compactDay, sh, sm))
                lines.append(String(format: "DTEND:%@T%02d%02d00", endDay, endRem / 60, endRem % 60))
                lines.append("TRANSP:OPAQUE")
            } else {
                let nextDay = DateHelpers.daysFrom(day, offset: 1).replacingOccurrences(of: "-", with: "")
                lines.append("DTSTART;VALUE=DATE:\(compactDay)")
                lines.append("DTEND;VALUE=DATE:\(nextDay)")
                lines.append("TRANSP:TRANSPARENT")
            }
            lines.append("SUMMARY:\(summary)")
            lines.append("DESCRIPTION:\(escapeICS(descParts.joined(separator: "\n")))")
            lines.append("END:VEVENT")
        }

        lines.append("END:VCALENDAR")
        return lines.joined(separator: "\r\n") + "\r\n"
    }

    private static func formatUTCStamp(_ date: Date) -> String {
        let df = DateFormatter()
        df.timeZone = TimeZone(secondsFromGMT: 0)
        df.dateFormat = "yyyyMMdd'T'HHmmss'Z'"
        return df.string(from: date)
    }

    private static func escapeICS(_ value: String) -> String {
        value
            .replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: ";", with: "\\;")
            .replacingOccurrences(of: ",", with: "\\,")
            .replacingOccurrences(of: "\r\n", with: "\\n")
            .replacingOccurrences(of: "\n", with: "\\n")
    }
}
