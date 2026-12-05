import AudioToolbox
import AVFoundation

/// Speaks safety alerts word for word with Apple's on-device voice, plus a vibration.
/// Separate from the AI and from VoiceLoop, so an alert is never reworded, skipped or
/// mixed up with the quiz audio. Works offline.
@MainActor
final class AlertSpeaker: NSObject, AVSpeechSynthesizerDelegate {
    private let synthesizer = AVSpeechSynthesizer()
    private var continuation: CheckedContinuation<Void, Never>?

    override init() {
        super.init()
        synthesizer.delegate = self
    }

    var isSpeaking: Bool { synthesizer.isSpeaking }

    /// Returns when the alert has been spoken. Ignored if another alert is still playing.
    func speak(_ text: String) async {
        guard !synthesizer.isSpeaking else { return }
        AudioServicesPlayAlertSound(kSystemSoundID_Vibrate)
        let utterance = AVSpeechUtterance(string: text)
        utterance.voice = AVSpeechSynthesisVoice(language: "en-GB")
        utterance.rate = AVSpeechUtteranceDefaultSpeechRate
        utterance.pitchMultiplier = 1.15  // a little higher than the co-driver, so it stands out
        utterance.volume = 1
        await withCheckedContinuation { continuation in
            self.continuation = continuation
            synthesizer.speak(utterance)
        }
    }

    nonisolated func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didFinish utterance: AVSpeechUtterance) {
        Task { @MainActor in self.finish() }
    }

    nonisolated func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didCancel utterance: AVSpeechUtterance) {
        Task { @MainActor in self.finish() }
    }

    private func finish() {
        let c = continuation
        continuation = nil
        c?.resume()
    }
}
