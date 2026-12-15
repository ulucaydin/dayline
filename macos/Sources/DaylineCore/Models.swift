import Foundation

public enum TaskSpace: String, Codable, CaseIterable, Sendable, Identifiable {
    case inbox
    case work
    case personal

    public var id: String { rawValue }

    public var label: String {
        switch self {
        case .inbox: return "Inbox"
        case .work: return "Work"
        case .personal: return "Personal"
        }
    }

    public var sfSymbol: String {
        switch self {
        case .inbox: return "tray"
        case .work: return "briefcase"
        case .personal: return "house"
        }
    }
}

public enum TaskPriority: String, Codable, CaseIterable, Sendable, Identifiable {
    case low
    case normal
    case high

    public var id: String { rawValue }

    public var label: String {
        switch self {
        case .low: return "Low"
        case .normal: return "Normal"
        case .high: return "High"
        }
    }

    public var scoreWeight: Int {
        switch self {
        case .high: return 32
        case .normal: return 10
        case .low: return 0
        }
    }
}

public enum EnergyMode: String, Codable, Sendable {
    case any
    case light
}

public enum SortMode: String, Codable, CaseIterable, Sendable, Identifiable {
    case smart
    case date
    case quick
    case newest

    public var id: String { rawValue }

    public var label: String {
        switch self {
        case .smart: return "Smart sort"
        case .date: return "Due date"
        case .quick: return "Shortest first"
        case .newest: return "Newest first"
        }
    }
}

public enum VoiceCaptureProvider: String, Codable, CaseIterable, Sendable, Identifiable {
    case device
    case gemini
    case openai
    case opus

    public var id: String { rawValue }

    public var label: String {
        switch self {
        case .device: return "Apple On-Device Speech"
        case .gemini: return "Google Gemini (Server)"
        case .openai: return "ChatGPT / OpenAI (Server)"
        case .opus: return "Claude Opus (Server)"
        }
    }

    public var subtitle: String {
        switch self {
        case .device: return "Instant private macOS dictation via SFSpeechRecognizer."
        case .gemini: return "Sends audio to your Dayline server for Gemini transcription & parsing."
        case .openai: return "Sends audio to your Dayline server for OpenAI transcription & parsing."
        case .opus: return "Dictates on Mac and sends transcript to your Dayline server for Claude cleanup."
        }
    }
}

public struct TaskStep: Codable, Equatable, Hashable, Sendable, Identifiable {
    public var id: String
    public var title: String
    public var done: Bool

    public init(id: String = UUID().uuidString.lowercased(), title: String, done: Bool = false) {
        self.id = id
        self.title = title
        self.done = done
    }
}

public struct DaylineTask: Codable, Equatable, Hashable, Sendable, Identifiable {
    public var id: String
    public var title: String
    public var space: TaskSpace
    public var due: String
    public var dueTime: String
    public var plan: String
    public var priority: TaskPriority
    public var minutes: Int?
    public var notes: String
    public var steps: [TaskStep]
    public var completedAt: Double?
    public var createdAt: Double
    public var updatedAt: Double
    public var sample: Bool

    public init(
        id: String = UUID().uuidString.lowercased(),
        title: String,
        space: TaskSpace = .inbox,
        due: String = "",
        dueTime: String = "",
        plan: String = "",
        priority: TaskPriority = .normal,
        minutes: Int? = nil,
        notes: String = "",
        steps: [TaskStep] = [],
        completedAt: Double? = nil,
        createdAt: Double = DateHelpers.nowEpochMs(),
        updatedAt: Double? = nil,
        sample: Bool = false
    ) {
        self.id = id
        self.title = String(title.trimmingCharacters(in: .whitespacesAndNewlines).prefix(140))
        self.space = space
        self.due = DateHelpers.validDate(due)
        self.dueTime = DateHelpers.validDueTime(dueTime)
        self.plan = DateHelpers.validDate(plan)
        self.priority = priority
        self.minutes = minutes.flatMap { (1...480).contains($0) ? $0 : nil }
        self.notes = String(notes.trimmingCharacters(in: .whitespacesAndNewlines).prefix(1800))
        self.steps = Array(steps.prefix(20))
        self.completedAt = completedAt
        self.createdAt = createdAt
        self.updatedAt = updatedAt ?? createdAt
        self.sample = sample
    }

    enum CodingKeys: String, CodingKey {
        case id, title, space, due, dueTime, plan, priority, minutes, notes, steps, completedAt, createdAt, updatedAt, sample
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let id = try c.decode(String.self, forKey: .id)
        let title = try c.decode(String.self, forKey: .title)
        let space = (try? c.decode(TaskSpace.self, forKey: .space)) ?? .inbox
        let due = (try? c.decode(String.self, forKey: .due)) ?? ""
        let dueTime = (try? c.decode(String.self, forKey: .dueTime)) ?? ""
        let plan = (try? c.decode(String.self, forKey: .plan)) ?? ""
        let priority = (try? c.decode(TaskPriority.self, forKey: .priority)) ?? .normal
        let minutes = try? c.decodeIfPresent(Int.self, forKey: .minutes)
        let notes = (try? c.decode(String.self, forKey: .notes)) ?? ""
        let steps = (try? c.decode([TaskStep].self, forKey: .steps)) ?? []
        let completedAt = try? c.decodeIfPresent(Double.self, forKey: .completedAt)
        let now = DateHelpers.nowEpochMs()
        let updatedAt = (try? c.decode(Double.self, forKey: .updatedAt)) ?? now
        let createdAt = (try? c.decode(Double.self, forKey: .createdAt)) ?? updatedAt
        let sample = (try? c.decode(Bool.self, forKey: .sample)) ?? false
        self.init(
            id: id,
            title: title,
            space: space,
            due: due,
            dueTime: dueTime,
            plan: plan,
            priority: priority,
            minutes: minutes,
            notes: notes,
            steps: steps,
            completedAt: completedAt,
            createdAt: createdAt,
            updatedAt: updatedAt,
            sample: sample
        )
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(id, forKey: .id)
        try c.encode(title, forKey: .title)
        try c.encode(space, forKey: .space)
        try c.encode(due, forKey: .due)
        try c.encode(dueTime, forKey: .dueTime)
        try c.encode(plan, forKey: .plan)
        try c.encode(priority, forKey: .priority)
        try c.encode(minutes, forKey: .minutes)
        try c.encode(notes, forKey: .notes)
        try c.encode(steps, forKey: .steps)
        try c.encode(completedAt, forKey: .completedAt)
        try c.encode(createdAt, forKey: .createdAt)
        try c.encode(updatedAt, forKey: .updatedAt)
        try c.encode(sample, forKey: .sample)
    }

    public var isCompleted: Bool { completedAt != nil }

    public var firstUncheckedStep: TaskStep? {
        steps.first { !$0.done }
    }

    public var completedStepsCount: Int {
        steps.filter(\.done).count
    }
}

public struct FocusSession: Codable, Equatable, Sendable {
    public var taskId: String
    public var durationSeconds: Int
    public var remainingSeconds: Int
    public var endAt: Date?

    public init(taskId: String, durationSeconds: Int, remainingSeconds: Int? = nil, endAt: Date? = nil) {
        self.taskId = taskId
        self.durationSeconds = max(60, durationSeconds)
        self.remainingSeconds = remainingSeconds ?? self.durationSeconds
        self.endAt = endAt
    }

    public var isRunning: Bool { endAt != nil }

    public func currentRemaining(now: Date = Date()) -> Int {
        guard let endAt else { return max(0, remainingSeconds) }
        return max(0, Int(ceil(endAt.timeIntervalSince(now))))
    }

    public func percentRemaining(now: Date = Date()) -> Double {
        guard durationSeconds > 0 else { return 0 }
        return min(100, max(0, (Double(currentRemaining(now: now)) / Double(durationSeconds)) * 100.0))
    }
}

public struct GCalStatus: Codable, Equatable, Sendable {
    public var available: Bool
    public var serverMode: Bool
    public var configured: Bool
    public var hasSecret: Bool
    public var connected: Bool
    public var clientId: String
    public var calendarId: String
    public var autoSync: Bool
    public var keepCompleted: Bool
    public var timeZone: String
    public var lastSyncedAt: Double?
    public var lastSummary: String
    public var lastError: String

    public init(
        available: Bool = false,
        serverMode: Bool = false,
        configured: Bool = false,
        hasSecret: Bool = false,
        connected: Bool = false,
        clientId: String = "",
        calendarId: String = "primary",
        autoSync: Bool = true,
        keepCompleted: Bool = false,
        timeZone: String = TimeZone.current.identifier,
        lastSyncedAt: Double? = nil,
        lastSummary: String = "",
        lastError: String = ""
    ) {
        self.available = available
        self.serverMode = serverMode
        self.configured = configured
        self.hasSecret = hasSecret
        self.connected = connected
        self.clientId = clientId
        self.calendarId = calendarId
        self.autoSync = autoSync
        self.keepCompleted = keepCompleted
        self.timeZone = timeZone
        self.lastSyncedAt = lastSyncedAt
        self.lastSummary = lastSummary
        self.lastError = lastError
    }
}

public struct GCalSyncResult: Codable, Equatable, Sendable {
    public var created: Int
    public var updated: Int
    public var removed: Int
    public var unchanged: Int
    public var summary: String
    public var status: GCalStatus?
}

public struct CaptureAvailability: Codable, Equatable, Sendable {
    public var canSaveKeys: Bool
    public var personalKeys: [String: Bool]
    public var providers: [String: Bool]

    public init(canSaveKeys: Bool = false, personalKeys: [String: Bool] = [:], providers: [String: Bool] = [:]) {
        self.canSaveKeys = canSaveKeys
        self.personalKeys = personalKeys
        self.providers = providers
    }
}

public struct DaylineBackup: Codable, Equatable, Sendable {
    public var format: String
    public var version: Int
    public var tasks: [DaylineTask]

    public init(tasks: [DaylineTask]) {
        self.format = "dayline"
        self.version = 1
        self.tasks = tasks
    }
}

public struct WorkspaceSnapshot: Codable, Equatable, Sendable {
    public var version: Int
    public var tasks: [DaylineTask]
    public var energy: EnergyMode
    public var focusMinutes: Int
    public var voiceProvider: VoiceCaptureProvider
    public var globalHotkeyEnabled: Bool
    public var sync: SyncState

    public init(
        version: Int = 1,
        tasks: [DaylineTask] = [],
        energy: EnergyMode = .any,
        focusMinutes: Int = 15,
        voiceProvider: VoiceCaptureProvider = .device,
        globalHotkeyEnabled: Bool = true,
        sync: SyncState = SyncState()
    ) {
        self.version = version
        self.tasks = tasks
        self.energy = energy
        self.focusMinutes = [5, 10, 15, 25].contains(focusMinutes) ? focusMinutes : 15
        self.voiceProvider = voiceProvider
        self.globalHotkeyEnabled = globalHotkeyEnabled
        self.sync = sync
    }
}
