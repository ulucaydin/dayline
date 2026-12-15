import AVFoundation
import Foundation
import Observation
import Speech

/// Thread-safe PCM accumulator for optional 16kHz mono 16-bit WAV server dictation.
private final class PCMBufferBox: @unchecked Sendable {
    private let lock = NSLock()
    private var samples = Data()
    private let maxBytes = 16_000 * 2 * 120 // up to 2 minutes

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

@Observable
@MainActor
public final class SpeechCoordinator {
    public var isListening = false
    public var isTranscribing = false
    public var transcript = ""
    public var errorMessage = ""

    private var audioEngine: AVAudioEngine?
    private var recognitionRequest: SFSpeechAudioBufferRecognitionRequest?
    private var recognitionTask: SFSpeechRecognitionTask?
    private let pcmBox = PCMBufferBox()
    private var activeProvider: VoiceCaptureProvider = .device
    private var activeServerURL = ""
    private var onTranscriptUpdate: ((String) -> Void)?

    public init() {}

    public func start(
        provider: VoiceCaptureProvider,
        serverURL: String,
        onUpdate: @escaping (String) -> Void
    ) {
        if isListening {
            stop()
            return
        }
        errorMessage = ""
        transcript = ""
        activeProvider = provider
        activeServerURL = serverURL
        onTranscriptUpdate = onUpdate

        Task {
            let micOK = await requestMicrophonePermission()
            guard micOK else {
                errorMessage = "Microphone access denied. Enable Dayline in System Settings → Privacy & Security → Microphone."
                return
            }

            if provider == .device || provider == .opus {
                let speechOK = await requestSpeechPermission()
                guard speechOK else {
                    errorMessage = "Speech Recognition permission denied. Enable Dayline in System Settings → Privacy & Security → Speech Recognition."
                    return
                }
                startAppleDictation()
            } else {
                startCloudRecording()
            }
        }
    }

    public func stop() {
        guard isListening else { return }
        isListening = false

        audioEngine?.inputNode.removeTap(onBus: 0)
        audioEngine?.stop()
        audioEngine = nil

        recognitionRequest?.endAudio()
        recognitionRequest = nil
        recognitionTask?.cancel()
        recognitionTask = nil

        let provider = activeProvider
        let serverURL = activeServerURL
        let currentText = transcript.trimmingCharacters(in: .whitespacesAndNewlines)

        if provider == .gemini || provider == .openai {
            let wav = pcmBox.buildWAV()
            pcmBox.reset()
            guard wav.count > 44, !serverURL.isEmpty else {
                if serverURL.isEmpty { errorMessage = "Set your Dayline server URL in Settings to use cloud transcription." }
                return
            }
            isTranscribing = true
            Task {
                defer { isTranscribing = false }
                do {
                    let api = DaylineAPIClient(baseURL: serverURL)
                    let text = try await api.transcribeAudio(wavData: wav, provider: provider)
                    if !text.isEmpty {
                        transcript = text
                        onTranscriptUpdate?(text)
                    }
                } catch {
                    errorMessage = error.localizedDescription
                }
            }
        } else if provider == .opus, !currentText.isEmpty, !serverURL.isEmpty {
            isTranscribing = true
            Task {
                defer { isTranscribing = false }
                let api = DaylineAPIClient(baseURL: serverURL)
                if let cleaned = try? await api.cleanupTranscript(text: currentText), !cleaned.isEmpty {
                    transcript = cleaned
                    onTranscriptUpdate?(cleaned)
                }
            }
        }
    }

    private func startAppleDictation() {
        guard let recognizer = SFSpeechRecognizer(locale: Locale.current), recognizer.isAvailable else {
            errorMessage = "Apple Speech Recognition is currently unavailable."
            return
        }

        let engine = AVAudioEngine()
        let request = SFSpeechAudioBufferRecognitionRequest()
        request.shouldReportPartialResults = true
        if recognizer.supportsOnDeviceRecognition {
            request.requiresOnDeviceRecognition = true
        }

        let inputNode = engine.inputNode
        let format = inputNode.outputFormat(forBus: 0)
        inputNode.removeTap(onBus: 0)
        inputNode.installTap(onBus: 0, bufferSize: 1024, format: format) { buffer, _ in
            request.append(buffer)
        }

        do {
            engine.prepare()
            try engine.start()
            self.audioEngine = engine
            self.recognitionRequest = request
            self.isListening = true

            self.recognitionTask = recognizer.recognitionTask(with: request) { [weak self] result, error in
                Task { @MainActor [weak self] in
                    guard let self else { return }
                    if let result {
                        let text = result.bestTranscription.formattedString
                        self.transcript = text
                        self.onTranscriptUpdate?(text)
                    }
                    if error != nil && self.isListening {
                        self.stop()
                    }
                }
            }
        } catch {
            errorMessage = "Could not start audio capture: \(error.localizedDescription)"
            isListening = false
        }
    }

    private func startCloudRecording() {
        pcmBox.reset()
        let engine = AVAudioEngine()
        let inputNode = engine.inputNode
        let inputFormat = inputNode.outputFormat(forBus: 0)
        guard let targetFormat = AVAudioFormat(
            commonFormat: .pcmFormatInt16,
            sampleRate: 16_000,
            channels: 1,
            interleaved: true
        ), let converter = AVAudioConverter(from: inputFormat, to: targetFormat) else {
            errorMessage = "Could not configure 16 kHz audio recorder."
            return
        }

        let box = self.pcmBox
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

        do {
            engine.prepare()
            try engine.start()
            self.audioEngine = engine
            self.isListening = true
        } catch {
            errorMessage = "Could not start recording: \(error.localizedDescription)"
            isListening = false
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
