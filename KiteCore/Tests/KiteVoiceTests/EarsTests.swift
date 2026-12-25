import AVFoundation
import Testing
@testable import KiteCore
@testable import KiteVoice

/// Plays recordings into Kite's ears at normal speed, as a microphone would.
final class FakeMicrophone: Microphone, @unchecked Sendable {
    enum Part { case quiet(Double), clip(String), gap(Double) }   // gap: the microphone restarts, so nothing arrives
    private let parts: [Part], failsAtEnd: Bool
    private let lock = NSLock()
    private var starts: [Date] = []
    init(_ parts: [Part], failsAtEnd: Bool = false) { self.parts = parts; self.failsAtEnd = failsAtEnd }
    /// When each part began.
    var began: [Date] { lock.withLock { starts } }

    func listen() async throws -> AsyncThrowingStream<Captured, Error> {
        let format = AVAudioFormat(standardFormatWithSampleRate: 24_000, channels: 1)!
        let clips = try parts.map { part -> [Float] in
            switch part {
            case .quiet(let s), .gap(let s): return [Float](repeating: 0, count: Int(s * 24_000))
            case .clip(let name):
                let f = try AVAudioFile(forReading: Bundle.module.url(forResource: "Recordings/\(name)", withExtension: "wav")!)
                let b = AVAudioPCMBuffer(pcmFormat: f.processingFormat, frameCapacity: AVAudioFrameCount(f.length))!
                try f.read(into: b)
                return Array(UnsafeBufferPointer(start: b.floatChannelData![0], count: Int(b.frameLength)))
            }
        }
        return AsyncThrowingStream { out in
            let task = Task {
                let start = Date()
                var done = 0
                for (part, clip) in zip(self.parts, clips) {
                    self.lock.withLock { self.starts.append(start.addingTimeInterval(Double(done) / 24_000)) }
                    for from in stride(from: 0, to: clip.count, by: 2400) {
                        let piece = Array(clip[from..<min(from + 2400, clip.count)])
                        let b = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 2400)!
                        b.frameLength = AVAudioFrameCount(piece.count)
                        b.floatChannelData![0].update(from: piece, count: piece.count)
                        let at = start.addingTimeInterval(Double(done) / 24_000)
                        done += piece.count
                        try await Task.sleep(for: .seconds(max(0, start.addingTimeInterval(Double(done) / 24_000).timeIntervalSinceNow)))
                        if case .gap = part { continue }
                        out.yield(Captured(buffer: b, at: at))
                    }
                }
                if self.failsAtEnd { out.finish(throwing: EarsError.interrupted) }
            }
            out.onTermination = { _ in task.cancel() }
        }
    }
    func hush() async {}
}

@Suite struct PhraseTests {
    private func phrase(guess: String, final: String) -> Utterance? {
        var p = Phrase()
        p.fed(seconds: 5, at: Date(timeIntervalSince1970: 100), level: 0)
        p.take(guess, start: 0, final: false)
        #expect(p.finished(now: Date().addingTimeInterval(9)) == nil)   // a guess can still change
        p.take(final, start: 3, final: true)
        return p.finished(now: Date().addingTimeInterval(9))
    }
    @Test func droppedWordIsKept() {
        let u = phrase(guess: "Yes.", final: ".")
        #expect(u?.text == "Yes." && u?.startedAt == Date(timeIntervalSince1970: 103))
    }
    @Test func noiseIsNotAYes() { #expect(phrase(guess: "Yes.", final: "") == nil) }
    @Test func finalWordsWin() { #expect(phrase(guess: "Yes", final: "Yesterday.")?.text == "Yesterday.") }
    @Test func waitsForAPause() {
        var p = Phrase()
        p.fed(seconds: 1, at: Date(), level: 0.2)
        p.take("Yes.", start: 0, final: true)
        #expect(p.finished() == nil && p.finished(now: Date().addingTimeInterval(1))?.text == "Yes.")
    }
}

@Suite struct EarsTests {
    /// The first `count` things heard.
    private func heard(_ mic: FakeMicrophone, _ count: Int = 1) async throws -> [Utterance] {
        let ears = AppleEars(microphone: mic, locale: Locale(identifier: "en_US"))
        var all: [Utterance] = []
        for try await u in try await ears.start() { all.append(u); if all.count == count { break } }
        await ears.stop()
        return all
    }
    @Test(.timeLimit(.minutes(1))) func transcribesRecording() async throws {
        let u = try await heard(FakeMicrophone([.quiet(0.5), .clip("whatsapp"), .quiet(5)]))
        #expect(SafetyGate.words(u[0].text).joined(separator: " ").contains("read my whatsapp messages"))
    }
    /// Approvals depend on this: a "yes" counts only if it began after the question ended.
    @Test(.timeLimit(.minutes(1))) func utteranceStartTimeIsWhenSpeechBegan() async throws {
        let mic = FakeMicrophone([.quiet(2), .clip("yes"), .quiet(5)])
        let u = try await heard(mic)
        #expect(SafetyGate.isYes(u[0].text))
        let late = u[0].startedAt.timeIntervalSince(mic.began[1])
        #expect(late > -0.3 && late < 0.5, "off by \(late) s")
    }
    /// Another app can make the microphone restart. Later words must still get their true time.
    @Test(.timeLimit(.minutes(1))) func startTimeSurvivesAMicrophoneRestart() async throws {
        let mic = FakeMicrophone([.quiet(0.5), .gap(1), .quiet(0.5), .clip("yes"), .quiet(5)])
        let u = try await heard(mic)
        #expect(SafetyGate.isYes(u[0].text))
        let late = u[0].startedAt.timeIntervalSince(mic.began[3])
        #expect(late > -0.3 && late < 0.5, "off by \(late) s")
    }
    /// "Yes" sent on by itself here would approve the wrong message.
    @Test(.timeLimit(.minutes(1))) func shortPauseDoesNotSplitAPhrase() async throws {
        let u = try await heard(FakeMicrophone([.quiet(0.5), .clip("yes"), .clip("but"), .quiet(5)]))
        #expect(!SafetyGate.isYes(u[0].text) && u[0].text.lowercased().contains("but make it"), "\(u[0].text)")
    }
    @Test(.timeLimit(.minutes(1))) func hearsOnePhraseAfterAnother() async throws {
        let u = try await heard(FakeMicrophone([.quiet(0.5), .clip("whatsapp"), .quiet(3), .clip("yes"), .quiet(5)]), 2)
        #expect(u.count == 2 && SafetyGate.isYes(u[1].text) && u[1].startedAt > u[0].startedAt)
    }
    @Test(.timeLimit(.minutes(1))) func interruptionEndsStreamWithError() async throws {
        let ears = AppleEars(microphone: FakeMicrophone([.quiet(0.5)], failsAtEnd: true), locale: Locale(identifier: "en_US"))
        await #expect(throws: EarsError.interrupted) { for try await _ in try await ears.start() {} }
        await ears.stop()
    }
}
