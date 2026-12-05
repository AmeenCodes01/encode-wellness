import AVFoundation
import Speech

struct HeardAnswer {
    let text: String
    let responseMs: Int
}

@MainActor
final class VoiceLoop: NSObject, AVSpeechSynthesizerDelegate {
    private let synthesizer = AVSpeechSynthesizer()
    private let recognizer = SFSpeechRecognizer(locale: Locale(identifier: "en-US"))
    private let engine = AVAudioEngine()
    private var speakContinuation: CheckedContinuation<Void, Never>?
    private var listenContinuation: CheckedContinuation<HeardAnswer, Never>?
    private var request: SFSpeechAudioBufferRecognitionRequest?
    private var task: SFSpeechRecognitionTask?
    private var silenceTimer: Timer?
    private var timeoutTimer: Timer?
    private var listenStartedAt = Date()
    private var firstWordAt: Date?
    private var transcript = ""

    var silenceWindow: TimeInterval = 1.6
    var answerTimeout: TimeInterval = 10

    override init() {
        super.init()
        synthesizer.delegate = self
    }

    static func requestPermissions() async -> Bool {
        let speech = await withCheckedContinuation { continuation in
            SFSpeechRecognizer.requestAuthorization { continuation.resume(returning: $0 == .authorized) }
        }
        let mic = await AVAudioApplication.requestRecordPermission()
        return speech && mic
    }

    func activateSession() throws {
        let session = AVAudioSession.sharedInstance()
        try session.setCategory(.playAndRecord, mode: .spokenAudio, options: [.duckOthers, .defaultToSpeaker, .allowBluetoothHFP, .allowBluetoothA2DP])
        try session.setActive(true)
        if session.currentRoute.outputs.contains(where: { $0.portType == .builtInReceiver }) {
            try? session.overrideOutputAudioPort(.speaker)
        }
    }

    func deactivateSession() {
        stop()
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
    }

    func speak(_ text: String) async {
        let utterance = AVSpeechUtterance(string: text)
        utterance.voice = AVSpeechSynthesisVoice(language: "en-US")
        utterance.rate = AVSpeechUtteranceDefaultSpeechRate
        utterance.volume = 1
        await withCheckedContinuation { continuation in
            speakContinuation = continuation
            synthesizer.speak(utterance)
        }
    }

    func listen() async -> HeardAnswer {
        await withCheckedContinuation { continuation in
            listenContinuation = continuation
            do {
                try startRecognition()
            } catch {
                finishListening()
            }
        }
    }

    func stop() {
        synthesizer.stopSpeaking(at: .immediate)
        finishListening()
    }

    private func startRecognition() throws {
        guard let recognizer, recognizer.isAvailable else { throw URLError(.cannotConnectToHost) }
        transcript = ""
        firstWordAt = nil
        listenStartedAt = Date()

        let request = SFSpeechAudioBufferRecognitionRequest()
        request.shouldReportPartialResults = true
        request.requiresOnDeviceRecognition = recognizer.supportsOnDeviceRecognition
        self.request = request

        let input = engine.inputNode
        input.removeTap(onBus: 0)
        input.installTap(onBus: 0, bufferSize: 1024, format: input.outputFormat(forBus: 0)) { buffer, _ in
            request.append(buffer)
        }
        engine.prepare()
        try engine.start()

        task = recognizer.recognitionTask(with: request) { [weak self] result, error in
            let text = result?.bestTranscription.formattedString
            let isFinal = result?.isFinal ?? false
            Task { @MainActor in
                guard let self else { return }
                if let text, !text.isEmpty {
                    if self.firstWordAt == nil { self.firstWordAt = Date() }
                    self.transcript = text
                    self.restartSilenceTimer()
                }
                if isFinal || error != nil { self.finishListening() }
            }
        }

        timeoutTimer = Timer.scheduledTimer(withTimeInterval: answerTimeout, repeats: false) { [weak self] _ in
            Task { @MainActor in
                guard let self, self.firstWordAt == nil else { return }
                self.finishListening()
            }
        }
    }

    private func restartSilenceTimer() {
        silenceTimer?.invalidate()
        silenceTimer = Timer.scheduledTimer(withTimeInterval: silenceWindow, repeats: false) { [weak self] _ in
            Task { @MainActor in self?.finishListening() }
        }
    }

    private func finishListening() {
        silenceTimer?.invalidate()
        timeoutTimer?.invalidate()
        if engine.isRunning {
            engine.stop()
            engine.inputNode.removeTap(onBus: 0)
        }
        request?.endAudio()
        task?.cancel()
        request = nil
        task = nil

        guard let continuation = listenContinuation else { return }
        listenContinuation = nil
        let reference = firstWordAt ?? Date()
        let ms = Int(reference.timeIntervalSince(listenStartedAt) * 1000)
        continuation.resume(returning: HeardAnswer(text: transcript, responseMs: ms))
    }

    nonisolated func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didFinish utterance: AVSpeechUtterance) {
        Task { @MainActor in self.resumeSpeaking() }
    }

    nonisolated func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didCancel utterance: AVSpeechUtterance) {
        Task { @MainActor in self.resumeSpeaking() }
    }

    private func resumeSpeaking() {
        let continuation = speakContinuation
        speakContinuation = nil
        continuation?.resume()
    }
}
