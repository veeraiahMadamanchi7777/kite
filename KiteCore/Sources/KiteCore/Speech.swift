import Foundation

/// Something heard, and when the person began saying it. The words usually arrive a moment later.
public struct Utterance {
    public let text: String, startedAt: Date
    public init(text: String, startedAt: Date) { self.text = text; self.startedAt = startedAt }
}

/// Deliver only finished phrases: "yes" on its own, sent on before "but make it fifteen", would count as approval.
/// `startedAt` has to be when the person began speaking, because approvals depend on it.
public protocol SpeechInput {
    func start() async throws -> AsyncThrowingStream<Utterance, Error>
    func stop() async
    /// True while someone is in the middle of a phrase, so Kite doesn't fall asleep on them.
    var isHearing: Bool { get async }
}

public protocol SpeechOutput {
    func speak(_ text: String) async throws   // returns when the sound ends
    func stop() async
}

/// Spots Kite's own voice coming back through the microphone.
public enum EchoFilter {
    /// True when at least 70% of the heard words are in what Kite is saying.
    public static func isEcho(heard: String, spoken: String) -> Bool {
        let h = SafetyGate.words(heard), s = Set(SafetyGate.words(spoken))
        return !h.isEmpty && Double(h.filter(s.contains).count) >= 0.7 * Double(h.count)
    }
}
