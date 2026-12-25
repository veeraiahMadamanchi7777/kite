import Foundation
import Testing
import KiteCore
@testable import KiteVoice

/// Collects sound instead of playing it.
actor FakePlayer: SoundPlayer {
    private(set) var got: [Float] = [], stops = 0
    func play(_ chunks: AsyncThrowingStream<[Float], Error>) async throws { for try await c in chunks { got += c } }
    func stop() async { stops += 1 }
}

@Suite struct KokoroVoiceTests {
    @Test func soundReachesThePlayer() async throws {
        let player = FakePlayer()
        let v = KokoroVoice(player: player) { text in
            AsyncThrowingStream { $0.yield([Float(text.count)]); $0.yield([0.5, -0.5]); $0.finish() }
        }
        try await v.speak("Hi Sam")
        #expect(await player.got == [6, 0.5, -0.5])
    }
    /// The conversation shows the words instead, and approves nothing.
    @Test func failureIsReported() async {
        let v = KokoroVoice(player: FakePlayer()) { _ in AsyncThrowingStream { $0.finish(throwing: PhoneError("No voice.")) } }
        await #expect(throws: PhoneError.self) { try await v.speak("Hi") }
    }
    @Test func stopEndsPlaybackAndSynthesis() async throws {
        let player = FakePlayer(), (sound, out) = AsyncThrowingStream<[Float], Error>.makeStream()
        let ended = Flag()
        out.onTermination = { _ in ended.set() }
        out.yield([1])
        let v = KokoroVoice(player: player) { _ in sound }
        let speaking = Task { try await v.speak("A long line") }
        try await until { await player.got.count == 1 }
        await v.stop()
        await #expect(throws: CancellationError.self) { try await speaking.value }
        #expect(await player.stops == 1)
        try await until { ended.isSet }
    }

    private func until(_ done: () async -> Bool) async throws {
        for _ in 0..<300 { if await done() { return }; try await Task.sleep(nanoseconds: 10_000_000) }
        Issue.record("timed out")
    }
}

final class Flag: @unchecked Sendable {
    private let lock = NSLock()
    private var on = false
    func set() { lock.withLock { on = true } }
    var isSet: Bool { lock.withLock { on } }
}
