import AVFoundation
import KiteCore
import Speech

/// A piece of sound from the microphone, and when it began.
public struct Captured: @unchecked Sendable {
    let buffer: AVAudioPCMBuffer, at: Date
}

public protocol Microphone: Sendable {
    func listen() async throws -> AsyncThrowingStream<Captured, Error>
    func hush() async
}

public enum EarsError: LocalizedError {
    case interrupted, notAllowed, noMicrophone, unavailable
    public var errorDescription: String? {
        switch self {
        case .interrupted: "The microphone was interrupted. Wake me to carry on."
        case .notAllowed: "Kite can't use the microphone. Turn it on in Settings."
        case .noMicrophone: "Kite can't find a microphone."
        case .unavailable: "This device can't turn speech into text."
        }
    }
}

/// Turns speech into text on the device, with Apple's own recogniser.
public actor AppleEars: SpeechInput {
    private let microphone: Microphone, locale: Locale
    private var running: Task<Void, Never>?, phrase = Phrase()

    public init(microphone: Microphone, locale: Locale = .current) {
        self.microphone = microphone
        // Stop words, yes and risky buttons are English, so Kite listens in English.
        self.locale = locale.language.languageCode == .english ? locale : Locale(identifier: "en_US")
    }

    public var isHearing: Bool { !phrase.isEmpty }

    public func start() async throws -> AsyncThrowingStream<Utterance, Error> {
        running?.cancel(); phrase = Phrase()
        guard SpeechTranscriber.isAvailable, let known = await SpeechTranscriber.supportedLocale(equivalentTo: locale)
        else { throw EarsError.unavailable }
        let transcriber = SpeechTranscriber(locale: known, transcriptionOptions: [], reportingOptions: [.volatileResults, .fastResults],
                                            attributeOptions: [.audioTimeRange])
        // The first use downloads Apple's speech model.
        try await AssetInventory.assetInstallationRequest(supporting: [transcriber])?.downloadAndInstall()
        guard let format = await SpeechAnalyzer.bestAvailableAudioFormat(compatibleWith: [transcriber]) else { throw EarsError.unavailable }
        let analyzer = SpeechAnalyzer(modules: [transcriber])
        try await analyzer.prepareToAnalyze(in: format)

        let (heard, out) = AsyncThrowingStream<Utterance, Error>.makeStream()
        let (sound, feed) = AsyncStream<AnalyzerInput>.makeStream()
        let captured = try await microphone.listen()
        do { try await analyzer.start(inputSequence: sound) } catch { await microphone.hush(); throw error }
        running = Task {
            do {
                try await withThrowingTaskGroup(of: Void.self) { group in
                    group.addTask {
                        var converter = Converter(to: format), end: Date?
                        for try await c in captured {
                            // The microphone restarted: fill the hole with silence, so later words keep their true time.
                            if let from = end, case let gap = c.at.timeIntervalSince(from), gap > 0.1, let b = format.silence(gap) {
                                await self.fed(b, Captured(buffer: b, at: from), level: 0)
                                feed.yield(AnalyzerInput(buffer: b))
                            }
                            end = c.at.addingTimeInterval(Double(c.buffer.frameLength) / c.buffer.format.sampleRate)
                            let b = try converter.convert(c.buffer)
                            await self.fed(b, c, level: c.buffer.level)
                            feed.yield(AnalyzerInput(buffer: b))
                        }
                        try Task.checkCancellation()
                    }
                    group.addTask { for try await r in transcriber.results { await self.take(r) } }
                    group.addTask {
                        while true {
                            try await Task.sleep(for: .milliseconds(50))
                            if await self.shouldSettle() { try await analyzer.finalize(through: nil) }
                            if let u = await self.finished() { out.yield(u) }
                        }
                    }
                    try await group.next()   // whichever ends first ends the rest
                    group.cancelAll()
                }
                out.finish()
            } catch is CancellationError { out.finish() } catch { out.finish(throwing: error) }
            feed.finish()
            await analyzer.cancelAndFinishNow()
        }
        return heard
    }

    public func stop() async {
        await microphone.hush()
        running?.cancel()
        await running?.value
        running = nil; phrase = Phrase()
    }

    private func fed(_ b: AVAudioPCMBuffer, _ c: Captured, level: Float) {
        phrase.fed(seconds: Double(b.frameLength) / b.format.sampleRate, at: c.at, level: level)
    }
    private func take(_ r: SpeechTranscriber.Result) {
        // The result can begin with silence, so use the first word's own time.
        let start = r.text.runs.lazy.compactMap(\.audioTimeRange).first?.start ?? r.range.start
        phrase.take(String(r.text.characters), start: start.seconds, final: r.isFinal)
    }
    private func shouldSettle() -> Bool { phrase.shouldSettle() }
    private func finished() -> Utterance? { phrase.finished() }
}

/// Collects words until the person has clearly stopped. A "yes" sent on too early would approve
/// something they were about to correct, so both the words and the sound must have gone quiet.
struct Phrase {
    private var settled = "", guess = "", start: Double?
    private var changed = Date(), loud = Date(), peak: Float = 0
    private var origin: Date?, asked = false
    private let pause: TimeInterval = 0.8, longest: TimeInterval = 2.5   // longest: in constant noise

    var isEmpty: Bool { settled.isEmpty && guess.isEmpty }

    mutating func fed(seconds: Double, at: Date, level: Float) {
        if origin == nil { origin = at }
        peak = max(peak * Float(pow(0.8, seconds)), level)   // forgets loud moments slowly
        if level > max(peak * 0.15, 0.002) { loud = Date() }
    }
    mutating func take(_ text: String, start s: Double, final: Bool) {
        var t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        // Apple's final result sometimes keeps only the full stop of a short "Yes.", with the right time.
        // An empty one means there were no words after all.
        if final, !t.isEmpty, !t.contains(where: \.isLetter), !t.contains(where: \.isNumber) { t = guess }
        if final, !t.isEmpty, start == nil { start = s }   // guesses don't know their time
        if t != guess { changed = Date(); asked = false }
        if final { settled += settled.isEmpty || t.isEmpty ? t : " " + t; guess = "" } else { guess = t }
    }
    func isOver(now: Date = Date()) -> Bool {
        let quiet = now.timeIntervalSince(changed)
        return !isEmpty && (quiet > longest || quiet > pause && now.timeIntervalSince(loud) > pause)
    }
    /// True once per pause: asking the recogniser again and again makes it lose short words.
    mutating func shouldSettle(now: Date = Date()) -> Bool {
        guard isOver(now: now), !guess.isEmpty, !asked else { return false }
        asked = true
        return true
    }
    /// The whole phrase, once it is over and nothing in it can still change.
    mutating func finished(now: Date = Date()) -> Utterance? {
        guard isOver(now: now), guess.isEmpty, let origin, let start else { return nil }
        defer { settled = ""; self.start = nil; asked = false }
        return Utterance(text: settled, startedAt: origin.addingTimeInterval(start))
    }
}

/// Changes microphone sound into the format the recogniser wants.
private extension AVAudioFormat {
    func silence(_ seconds: Double) -> AVAudioPCMBuffer? {
        let frames = AVAudioFrameCount(seconds * sampleRate)
        guard let b = AVAudioPCMBuffer(pcmFormat: self, frameCapacity: frames) else { return nil }
        b.frameLength = frames
        for part in UnsafeMutableAudioBufferListPointer(b.mutableAudioBufferList) { memset(part.mData, 0, Int(part.mDataByteSize)) }
        return b
    }
}

private struct Converter {
    let format: AVAudioFormat
    private var converter: AVAudioConverter?
    init(to format: AVAudioFormat) { self.format = format }

    mutating func convert(_ b: AVAudioPCMBuffer) throws -> AVAudioPCMBuffer {
        if b.format == format { return b }
        if converter?.inputFormat != b.format {
            converter = AVAudioConverter(from: b.format, to: format)
            converter?.primeMethod = .none                          // no added delay, so times stay right
            if b.format.channelCount > 1 { converter?.channelMap = [0] }
        }
        let room = AVAudioFrameCount(Double(b.frameLength) * format.sampleRate / b.format.sampleRate) + 64
        guard let converter, let out = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: room) else { throw EarsError.noMicrophone }
        nonisolated(unsafe) var given = false
        var problem: NSError?
        converter.convert(to: out, error: &problem) { _, status in
            status.pointee = given ? .noDataNow : .haveData
            defer { given = true }
            return given ? nil : b
        }
        if let problem { throw problem }
        return out
    }
}

private extension AVAudioPCMBuffer {
    /// How loud this is, from 0 to 1.
    var level: Float {
        guard let s = floatChannelData?[0], frameLength > 0 else { return 0 }
        var sum: Float = 0
        for i in 0..<Int(frameLength) { sum += s[i] * s[i] }
        return (sum / Float(frameLength)).squareRoot()
    }
}
