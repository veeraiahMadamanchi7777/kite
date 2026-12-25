import Foundation
import Testing
@testable import KiteVoice

/// Plays silence on the real speaker.
@Suite(.serialized) struct AudioIOTests {
    private func silence(_ seconds: Double) -> AsyncThrowingStream<[Float], Error> {
        AsyncThrowingStream { $0.yield([Float](repeating: 0, count: Int(seconds * 24_000))); $0.finish() }
    }
    @Test func returnsWhenSoundEnds() async throws {
        let io = AudioIO(), start = Date()
        try await io.play(silence(0.5))
        let t = Date().timeIntervalSince(start)
        #expect(t >= 0.45 && t < 3)
    }
    @Test func stopCutsSoundShortAndCanPlayAgain() async throws {
        let io = AudioIO(), start = Date(), long = silence(20)
        let playing = Task { try await io.play(long) }
        try await Task.sleep(nanoseconds: 500_000_000)
        await io.stop()
        await #expect(throws: CancellationError.self) { try await playing.value }
        #expect(Date().timeIntervalSince(start) < 5)
        try await io.play(silence(0.1))
    }
}
