import AVFoundation
import Foundation
import Observation
import Speech

/// Thread-safe PCM accumulator for optional 16kHz mono 16-bit WAV server dictation.
private final class PCMBufferBox: @unchecked Sendable {
    private let lock = NSLock()
    private var samples = Data()
    private let maxBytes = 16_000 * 2 * 420 // server limit

    func append(_ chunk: Data) {
        lock.lock()
        defer { lock.unlock() }
        let remaining = maxBytes - samples.count
        if remaining > 0 {
            samples.append(chunk.prefix(remaining))
        }
    }

    func reset() {
        lock.lock()
        samples.removeAll(keepingCapacity: false)
        lock.unlock()
    }

    func buildWAV() -> Data {
        lock.lock()
        let pcm = samples
        lock.unlock()
        guard !pcm.isEmpty else { return Data() }

        var wav = Data(capacity: 44 + pcm.count)
        func appendLE32(_ v: UInt32) {
            var le = v.littleEndian
            withUnsafeBytes(of: &le) { wav.append(contentsOf: $0) }
        }
        func appendLE16(_ v: UInt16) {
            var le = v.littleEndian
            withUnsafeBytes(of: &le) { wav.append(contentsOf: $0) }
        }

        wav.append(contentsOf: "RIFF".utf8)
        appendLE32(UInt32(36 + pcm.count))
        wav.append(contentsOf: "WAVE".utf8)
        wav.append(contentsOf: "fmt ".utf8)
        appendLE32(16)            // PCM fmt chunk size
        appendLE16(1)             // PCM audio format
        appendLE16(1)             // Mono
        appendLE32(16_000)        // 16 kHz sample rate
        appendLE32(16_000 * 2)    // Byte rate
        appendLE16(2)             // Block align
        appendLE16(16)            // 16-bit samples
        wav.append(contentsOf: "data".utf8)
        appendLE32(UInt32(pcm.count))
        wav.append(pcm)
        return wav
    }
}


private enum CaptureError: Error { case format }

public enum VoiceProblem: Equatable, Sendable, Error {
    case noServer, missingKey, billing, rejected, rateLimit, unavailable

    public init(code: String?, status: Int?) {
        switch code {
        case "missing_key": self = .missingKey
        case "billing": self = .billing
        case "key_rejected": self = .rejected
        case "rate_limit": self = .rateLimit
        default: self = status == 402 ? .billing : (status == 429 ? .rateLimit : .unavailable)
        }
    }

    public func message(for provider: VoiceCaptureProvider) -> String {
        let name = provider == .gemini ? "Gemini" : "OpenAI"
        switch self {
        case .noServer: return "Set your Dayline server URL in Settings."
        case .missingKey: return "Add your \(name) API key in Settings → Voice & Capture."
        case .billing: return "\(name) API credits unavailable. Check billing or replace the key."
        case .rejected: return "\(name) rejected access. Check the API key and permissions."
        case .rateLimit: return "\(name) rate limit reached. Try again shortly."
        case .unavailable: return "\(name) couldn’t process this recording."
        }
    }
}

extension VoiceCaptureProvider {
    public var usesCloudAudio: Bool { self == .openai || self == .gemini }

    public func localReason(server: String, available: Bool?, recentFailure: VoiceProblem?) -> VoiceProblem? {
        guard usesCloudAudio else { return nil }
        if server.isEmpty { return .noServer }
        if available == false { return .missingKey }
        return recentFailure
    }
}

@Observable
@MainActor
public final class SpeechCoordinator {
    public enum Phase { case idle, starting, listening, finishing }
    public private(set) var phase: Phase = .idle
    public private(set) var transcript = ""
    public private(set) var errorMessage = ""
    public private(set) var fallbackNotice = ""
    public private(set) var activeProvider: VoiceCaptureProvider = .device
    private var failures: [VoiceCaptureProvider: (issue: VoiceProblem, until: Date)] = [:]

    public func recentFailure(_ provider: VoiceCaptureProvider) -> VoiceProblem? {
        guard let failure = failures[provider], failure.until > Date() else { return nil }
        return failure.issue
    }

    public func retryCloud(_ provider: VoiceCaptureProvider) { failures[provider] = nil }

    private var engine: AVAudioEngine?
    private var request: SFSpeechAudioBufferRecognitionRequest?
    private var recognition: SFSpeechRecognitionTask?
    private var audio = PCMBufferBox()
    private var server = ""
    private var generation = 0
    private var segment = 0
    private var prefix = ""
    private var timer: Task<Void, Never>?
    private var upload: Task<Void, Never>?
    private var completion: ((VoiceResult, String) -> Void)?

    public init() {}

    public func start(provider: VoiceCaptureProvider, serverURL: String, minutes: Int,
                      available: Bool? = nil, onFinish: @escaping (VoiceResult, String) -> Void) {
        guard phase == .idle else { return }
        cancel()
        let id = generation
        let reason = provider.localReason(server: serverURL, available: available, recentFailure: recentFailure(provider))
        fallbackNotice = reason?.message(for: provider) ?? ""
        activeProvider = reason == nil ? provider : .device
        server = serverURL
        completion = onFinish
        phase = .starting
        Task { [self] in
            let allowed = await requestMicrophonePermission()
            guard id == generation else { return }
            guard allowed else { fail("Allow Dayline to use the microphone in System Settings → Privacy & Security."); return }
            if !activeProvider.usesCloudAudio {
                let permitted = await requestSpeechPermission()
                guard id == generation else { return }
                guard permitted else { fail("Enable Speech Recognition for Dayline in System Settings → Privacy & Security."); return }
                startApple(id)
            } else {
                startCloud()
            }
            guard phase == .listening else { return }
            timer = Task { [weak self] in
                try? await Task.sleep(for: .seconds(60 * min(7, max(1, minutes))))
                if !Task.isCancelled, self?.generation == id { self?.stop() }
            }
        }
    }

    private func stopEngine() {
        engine?.inputNode.removeTap(onBus: 0)
        engine?.stop()
        engine = nil
    }

    public func cancel() {
        generation += 1
        timer?.cancel()
        upload?.cancel()
        stopEngine()
        if phase == .listening { request?.endAudio() }
        request = nil
        recognition?.cancel()
        recognition = nil
        audio = PCMBufferBox()
        completion = nil
        prefix = ""
        transcript = ""
        errorMessage = ""
        fallbackNotice = ""
        phase = .idle
    }

    private func fail(_ message: String) {
        let draft = transcript
        let notice = fallbackNotice
        cancel()
        fallbackNotice = notice
        transcript = draft
        errorMessage = message
    }

    public func stop() {
        guard phase == .listening else { return }
        timer?.cancel()
        phase = .finishing
        stopEngine()
        let id = generation
        if let request {
            // Let Speech deliver trailing words before falling back to the last partial.
            request.endAudio()
            timer = Task { [weak self] in
                try? await Task.sleep(for: .seconds(2))
                if !Task.isCancelled, self?.generation == id { self?.finishApple() }
            }
        } else {
            let wav = audio.buildWAV()
            audio.reset()
            guard wav.count > 44 else { fail("No sound recorded. Try again."); return }
            upload = Task {
                guard id == generation else { return }
                let provider = activeProvider
                do {
                    let result = try await DaylineAPIClient(baseURL: server).transcribeAudio(wavData: wav, provider: provider)
                    guard id == generation else { return }
                    retryCloud(provider)
                    deliver(result)
                } catch {
                    guard id == generation, !Task.isCancelled else { return }
                    let issue = error as? VoiceProblem ?? .unavailable
                    // Avoid repeatedly uploading audio to a blocked account. A new key resets this immediately.
                    if issue != .unavailable {
                        failures[provider] = (issue, Date().addingTimeInterval(issue == .rateLimit ? 60 : 300))
                    }
                    fallbackNotice = issue.message(for: provider)
                    activeProvider = .device
                    await recoverRecording(wav, id: id)
                }
            }
        }
    }

    private func finishApple() {
        guard phase == .finishing, request != nil else { return }
        timer?.cancel()
        segment += 1
        request = nil
        recognition?.cancel()
        recognition = nil
        let text = transcript.trimmingCharacters(in: .whitespacesAndNewlines)
        guard activeProvider == .opus, !text.isEmpty, !server.isEmpty else { deliver(VoiceResult(text: text)); return }
        let id = generation
        upload = Task {
            let cleaned = try? await DaylineAPIClient(baseURL: server).cleanupTranscript(text: text)
            if id == generation { deliver(VoiceResult(text: cleaned.flatMap { $0.isEmpty ? nil : $0 } ?? text)) }
        }
    }

    private func deliver(_ result: VoiceResult) {
        guard phase == .finishing else { return }
        guard !result.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            fail("No speech detected. Try again."); return
        }
        let callback = completion
        let notice = fallbackNotice
        cancel()
        callback?(result, notice)
    }

    // Replay the already captured audio in memory. Never upload to a different provider.
    private func recoverRecording(_ wav: Data, id: Int) async {
        let allowed = await requestSpeechPermission()
        guard generation == id, !Task.isCancelled else { return }
        guard allowed else {
            fail("Allow Speech Recognition in System Settings → Privacy & Security for local recovery.")
            return
        }
        guard let recognizer = SFSpeechRecognizer(locale: Locale.current), recognizer.isAvailable,
              recognizer.supportsOnDeviceRecognition, let buffer = Self.recoveryBuffer(wav) else {
            fail("On-device speech is unavailable for this language.")
            return
        }
        let req = SFSpeechAudioBufferRecognitionRequest()
        req.requiresOnDeviceRecognition = true
        req.shouldReportPartialResults = false
        req.addsPunctuation = true
        request = req
        recognition = Self.recognize(recognizer, req) { [weak self] text, final, failed in
            guard let self, generation == id, phase == .finishing else { return }
            if final, let text { deliver(VoiceResult(text: text)) }
            else if failed { fail("Couldn’t recover speech on this Mac. Please try again.") }
        }
        req.append(buffer)
        req.endAudio()
        let timeout = 30 + Int(buffer.frameLength) / 16_000
        timer = Task { [weak self] in
            try? await Task.sleep(for: .seconds(timeout))
            if !Task.isCancelled, self?.generation == id { self?.fail("Local speech recognition timed out.") }
        }
    }

    // PCMBufferBox writes a fixed 44-byte header followed by mono, little-endian Int16 samples.
    package static func recoveryBuffer(_ wav: Data) -> AVAudioPCMBuffer? {
        guard wav.count > 44, wav.count <= 44 + 420 * 32_000, wav.count.isMultiple(of: 2),
              let format = AVAudioFormat(standardFormatWithSampleRate: 16_000, channels: 1),
              let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount((wav.count - 44) / 2)),
              let samples = buffer.floatChannelData?[0] else { return nil }
        buffer.frameLength = buffer.frameCapacity
        wav.withUnsafeBytes { bytes in
            for index in 0..<Int(buffer.frameLength) {
                let sample = bytes.loadUnaligned(fromByteOffset: 44 + index * 2, as: Int16.self)
                samples[index] = Float(Int16(littleEndian: sample)) / 32768
            }
        }
        return buffer
    }

    private func startApple(_ id: Int) {
        guard let recognizer = SFSpeechRecognizer(locale: Locale.current), recognizer.isAvailable,
              recognizer.supportsOnDeviceRecognition else {
            fail("On-device speech is unavailable for this language. Try another provider in Settings."); return
        }
        let engine = AVAudioEngine()
        let req = SFSpeechAudioBufferRecognitionRequest()
        req.shouldReportPartialResults = true
        req.addsPunctuation = true
        req.requiresOnDeviceRecognition = true
        let input = engine.inputNode
        let format = input.outputFormat(forBus: 0)
        guard format.sampleRate > 0, format.channelCount > 0 else { fail("No microphone available."); return }
        Self.installSpeechTap(input, format, req)
        self.engine = engine
        request = req
        do {
            engine.prepare()
            try engine.start()
            phase = .listening
        } catch { fail("Couldn’t start microphone: \(error.localizedDescription)"); return }
        segment += 1
        let part = segment
        recognition = Self.recognize(recognizer, req) { [weak self] text, final, failed in
            guard let self, generation == id, segment == part else { return }
            if let text, !text.isEmpty { transcript = prefix + text }
            guard final || failed else { return }
            if phase == .finishing { finishApple(); return }
            guard phase == .listening else { return }
            if failed && !final { fail("Speech recognition stopped. Try again or type your task."); return }
            // Apple may finalize a segment before the user stops talking.
            prefix = transcript.isEmpty ? "" : transcript + ". "
            stopEngine()
            startApple(id)
        }
    }

    // Audio callbacks run off the main actor.
    nonisolated private static func installSpeechTap(_ input: AVAudioInputNode, _ format: AVAudioFormat,
                                                      _ request: SFSpeechAudioBufferRecognitionRequest) {
        input.installTap(onBus: 0, bufferSize: 1024, format: format) { buffer, _ in request.append(buffer) }
    }

    nonisolated private static func recognize(_ recognizer: SFSpeechRecognizer,
        _ request: SFSpeechAudioBufferRecognitionRequest,
        update: @escaping @MainActor @Sendable (String?, Bool, Bool) -> Void) -> SFSpeechRecognitionTask {
        recognizer.recognitionTask(with: request) { result, error in
            let text = result?.bestTranscription.formattedString
            let final = result?.isFinal == true
            let failed = error != nil
            Task { @MainActor in update(text, final, failed) }
        }
    }

    private func startCloud() {
        let engine = AVAudioEngine()
        let input = engine.inputNode
        let format = input.outputFormat(forBus: 0)
        guard format.sampleRate > 0, format.channelCount > 0 else { fail("No microphone available."); return }
        do {
            try Self.installCloudTap(input, format, audio)
            self.engine = engine
            engine.prepare()
            try engine.start()
            phase = .listening
        } catch { fail("Couldn’t start recording: \(error.localizedDescription)") }
    }

    nonisolated private static func installCloudTap(_ inputNode: AVAudioInputNode, _ inputFormat: AVAudioFormat,
                                                     _ box: PCMBufferBox) throws {
        guard let targetFormat = AVAudioFormat(
            commonFormat: .pcmFormatInt16,
            sampleRate: 16_000,
            channels: 1,
            interleaved: true
        ), let converter = AVAudioConverter(from: inputFormat, to: targetFormat) else {
            throw CaptureError.format
        }

        inputNode.removeTap(onBus: 0)
        inputNode.installTap(onBus: 0, bufferSize: 2048, format: inputFormat) { buffer, _ in
            let ratio = targetFormat.sampleRate / max(1, inputFormat.sampleRate)
            let capacity = AVAudioFrameCount(Double(buffer.frameLength) * ratio) + 64
            guard let converted = AVAudioPCMBuffer(pcmFormat: targetFormat, frameCapacity: capacity) else { return }
            var err: NSError?
            var consumed = false
            converter.convert(to: converted, error: &err) { _, outStatus in
                if consumed {
                    outStatus.pointee = .noDataNow
                    return nil
                }
                consumed = true
                outStatus.pointee = .haveData
                return buffer
            }
            if err == nil, converted.frameLength > 0, let int16Ptr = converted.int16ChannelData {
                let byteCount = Int(converted.frameLength) * MemoryLayout<Int16>.size
                box.append(Data(bytes: int16Ptr[0], count: byteCount))
            }
        }

    }

    private func requestMicrophonePermission() async -> Bool {
        switch AVCaptureDevice.authorizationStatus(for: .audio) {
        case .authorized:
            return true
        case .notDetermined:
            return await withCheckedContinuation { cont in
                AVCaptureDevice.requestAccess(for: .audio) { granted in
                    cont.resume(returning: granted)
                }
            }
        default:
            return false
        }
    }

    private func requestSpeechPermission() async -> Bool {
        switch SFSpeechRecognizer.authorizationStatus() {
        case .authorized:
            return true
        case .notDetermined:
            return await withCheckedContinuation { cont in
                SFSpeechRecognizer.requestAuthorization { status in
                    cont.resume(returning: status == .authorized)
                }
            }
        default:
            return false
        }
    }
}
