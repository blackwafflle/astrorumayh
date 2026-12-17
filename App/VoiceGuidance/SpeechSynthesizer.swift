import AVFoundation
import AppCore
import VoiceGuidance

/// AVSpeechSynthesizer-backed guidance voice.
///
/// Audio session: `.playback` + `.voicePrompt` mode (Apple's mode for navigation prompts — CarPlay
/// routes it correctly and it ducks/pauses spoken audio such as podcasts), activated only while
/// speaking and deactivated with `.notifyOthersOnDeactivation` so music returns to full volume.
@MainActor
final class SpeechSynthesizer: NSObject, SpeechSynthesizing, AVSpeechSynthesizerDelegate {
    private let synth = AVSpeechSynthesizer()
    weak var coordinator: VoiceGuidanceCoordinator?
    private var interruptionObserver: NSObjectProtocol?

    override init() {
        super.init()
        synth.delegate = self
        synth.usesApplicationAudioSession = true
        interruptionObserver = NotificationCenter.default.addObserver(
            forName: AVAudioSession.interruptionNotification, object: nil, queue: .main
        ) { [weak self] note in
            guard let raw = note.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt,
                  let type = AVAudioSession.InterruptionType(rawValue: raw) else { return }
            MainActor.assumeIsolated {
                // Phone calls / Siri: stop talking; stale prompts are dropped by the coordinator.
                self?.coordinator?.isInterrupted = (type == .began)
            }
        }
    }

    var isSpeaking: Bool { synth.isSpeaking }

    func speak(_ text: String, language: AppLanguage) {
        let session = AVAudioSession.sharedInstance()
        do {
            try session.setCategory(.playback, mode: .voicePrompt, options: [.duckOthers, .interruptSpokenAudioAndMixWithOthers])
            try session.setActive(true)
        } catch {
            return // e.g. during a phone call; the prompt is skipped rather than queued indefinitely
        }
        let utterance = AVSpeechUtterance(string: text)
        utterance.voice = AVSpeechSynthesisVoice(language: language.speechVoiceIdentifier)
        utterance.prefersAssistiveTechnologySettings = true
        synth.speak(utterance)
    }

    func stopSpeaking() {
        synth.stopSpeaking(at: .immediate)
    }

    private func finished() {
        if !synth.isSpeaking {
            try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
        }
        coordinator?.didFinishSpeaking()
    }

    nonisolated func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didFinish utterance: AVSpeechUtterance) {
        Task { @MainActor in self.finished() }
    }

    nonisolated func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didCancel utterance: AVSpeechUtterance) {
        Task { @MainActor in self.finished() }
    }
}
