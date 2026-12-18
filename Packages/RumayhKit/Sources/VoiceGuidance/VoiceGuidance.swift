import Foundation
import AppCore
import NavigationEngine

/// Platform speech engine (AVSpeechSynthesizer on iOS). Implemented in the app target.
@MainActor
public protocol SpeechSynthesizing: AnyObject {
    var isSpeaking: Bool { get }
    func speak(_ text: String, language: AppLanguage)
    func stopSpeaking()
}

/// Single owner of spoken guidance. Navigation state feeds announcements here exactly once;
/// neither the iPhone UI nor CarPlay ever talks to the synthesizer directly, so connecting a
/// second screen can never duplicate prompts.
@MainActor
public final class VoiceGuidanceCoordinator {
    public private(set) var isMuted: Bool
    private let synthesizer: SpeechSynthesizing
    private var queue: [Announcement] = []
    /// Announcements older than this are stale (e.g. delayed by a phone call) and dropped.
    public var maximumAge: TimeInterval = 6
    /// Keys spoken recently (guards against re-delivery after reconnect/restore).
    private var recentKeys: [String] = []
    public private(set) var spokenLog: [Announcement] = []
    public var keepsLog = false
    /// Set while the audio session is interrupted (phone call, Siri).
    public var isInterrupted = false {
        didSet { if isInterrupted { synthesizer.stopSpeaking() } else { drain() } }
    }

    public init(synthesizer: SpeechSynthesizing, muted: Bool = false) {
        self.synthesizer = synthesizer
        self.isMuted = muted
    }

    public func setMuted(_ muted: Bool) {
        isMuted = muted
        if muted { queue.removeAll(); synthesizer.stopSpeaking() }
    }

    public func enqueue(_ a: Announcement, now: Date = Date()) {
        guard !isMuted, !recentKeys.contains(a.key) else { return }
        recentKeys.append(a.key)
        if recentKeys.count > 64 { recentKeys.removeFirst(recentKeys.count - 64) }
        // A newer instruction supersedes anything still waiting.
        queue = [a]
        drain(now: now)
    }

    /// Call from the synthesizer's did-finish callback.
    public func didFinishSpeaking() { drain() }

    public func cancelAll() {
        queue.removeAll()
        synthesizer.stopSpeaking()
    }

    private func drain(now: Date = Date()) {
        guard !isInterrupted, !synthesizer.isSpeaking else { return }
        while let next = queue.first {
            queue.removeFirst()
            if now.timeIntervalSince(next.createdAt) > maximumAge { continue }
            if keepsLog { spokenLog.append(next) }
            synthesizer.speak(next.text, language: next.language)
            return
        }
    }
}
