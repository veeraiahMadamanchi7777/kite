import Foundation
import KiteCore

/// A pretend voice. Each line "plays" until `finish()`, `stop()` or its duration.
public final class FakeVoice: SpeechOutput, @unchecked Sendable {
    private let lock = NSLock()
    private var lines: [String] = [], playing = false, stopCount = 0
    private let duration: TimeInterval, fails: Bool
    public init(duration: TimeInterval = 0.02, fails: Bool = false) { self.duration = duration; self.fails = fails }

    private func locked<T>(_ f: () -> T) -> T { lock.lock(); defer { lock.unlock() }; return f() }
    public var spoken: [String] { locked { lines } }
    public var isPlaying: Bool { locked { playing } }
    public var stops: Int { locked { stopCount } }

    public func speak(_ text: String) async throws {
        locked { lines.append(text) }
        if fails { throw PhoneError("No voice.") }
        locked { playing = true }
        let end = Date().addingTimeInterval(duration)
        while isPlaying, Date() < end { try? await Task.sleep(nanoseconds: 1_000_000); if Task.isCancelled { break } }
        locked { playing = false }
    }
    public func finish() { locked { playing = false } }
    public func stop() async { locked { playing = false; stopCount += 1 } }
}

/// Pretend ears: tests decide what is heard and when it began.
public final class FakeEars: SpeechInput, @unchecked Sendable {
    private let lock = NSLock()
    private var out: AsyncThrowingStream<Utterance, Error>.Continuation?
    private var busy = false
    public init() {}
    /// Whether someone is in the middle of a phrase.
    public var talking: Bool { get { lock.withLock { busy } } set { lock.withLock { busy = newValue } } }
    public var isHearing: Bool { talking }
    private func current() -> AsyncThrowingStream<Utterance, Error>.Continuation? { lock.lock(); defer { lock.unlock() }; return out }
    private func set(_ c: AsyncThrowingStream<Utterance, Error>.Continuation?) { lock.lock(); defer { lock.unlock() }; out = c }

    public func start() async throws -> AsyncThrowingStream<Utterance, Error> {
        let (s, c) = AsyncThrowingStream<Utterance, Error>.makeStream(); set(c); return s
    }
    public func stop() async { current()?.finish(); set(nil) }
    public func hear(_ text: String, began: Date = Date()) { current()?.yield(Utterance(text: text, startedAt: began)) }
    public func fail(_ e: Error) { current()?.finish(throwing: e) }
}
