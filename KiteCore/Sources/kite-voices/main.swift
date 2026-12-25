import AVFoundation
import KiteVoice

// Plays sample voices so you can pick one by ear. The first run downloads the voice model.
//   kite-voices                    a few American and British voices
//   kite-voices NAME [NAME ...]    only these, such as af_heart
//   kite-voices --time NAME        ten tries, with the time until sound is ready
//   kite-voices --save FILE TEXT   makes a recording, for the listening tests
var names = Array(CommandLine.arguments.dropFirst())
if names.count == 3, names[0] == "--save" {
    do { try await save(names[2], to: names[1]) } catch { print(error.localizedDescription); exit(1) }
    exit(0)
}
let timing = names.first == "--time"
if timing { names.removeFirst() }
if names.isEmpty { names = timing ? ["af_heart"] : ["af_heart", "af_bella", "am_michael", "am_fenrir", "bf_emma"] }

/// Passes sound on and notes when the first of it was ready.
final class TimedPlayer: SoundPlayer, @unchecked Sendable {
    let player = AudioIO()
    private(set) var first: Date?
    func play(_ chunks: AsyncThrowingStream<[Float], Error>) async throws {
        first = nil
        var i = chunks.makeAsyncIterator()
        let (all, out) = AsyncThrowingStream<[Float], Error>.makeStream()
        async let done: Void = player.play(all)
        do {
            while let c = try await i.next() { if first == nil { first = Date() }; out.yield(c) }
            out.finish()
        } catch { out.finish(throwing: error) }
        try await done
    }
    func stop() async { await player.stop() }
}

/// Keeps sound instead of playing it.
actor Recorder: SoundPlayer {
    private(set) var sound: [Float] = []
    func play(_ chunks: AsyncThrowingStream<[Float], Error>) async throws { for try await c in chunks { sound += c } }
    func stop() async {}
}

func save(_ text: String, to path: String) async throws {
    let recorder = Recorder()
    try await KokoroVoice(player: recorder).speak(text)
    let sound = await recorder.sound, format = AVAudioFormat(standardFormatWithSampleRate: 24_000, channels: 1)!
    let b = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(sound.count))!
    b.frameLength = b.frameCapacity
    b.floatChannelData![0].update(from: sound, count: sound.count)
    try AVAudioFile(forWriting: URL(filePath: path), settings: [
        AVFormatIDKey: kAudioFormatLinearPCM, AVSampleRateKey: 24_000, AVNumberOfChannelsKey: 1, AVLinearPCMBitDepthKey: 16,
    ]).write(from: b)
}

do {
    let player = TimedPlayer()
    for name in names {
        let voice = KokoroVoice(voice: name, player: player), loading = Date()
        try await voice.prepare()
        print(name, String(format: "(ready in %.1f s)", Date().timeIntervalSince(loading)))
        if timing {
            var times: [Double] = []
            for _ in 0..<10 {
                let start = Date()
                try await voice.speak("Ready. Should I send it?")
                times.append((player.first ?? Date()).timeIntervalSince(start))
            }
            times.sort()
            print(String(format: "Until sound is ready: middle %.2f s, slowest %.2f s (aim: under 0.70)", times[5], times[9]))
        } else {
            for line in ["Hey, what can I do for you?", "Sam says: running late, can we do 7:30 instead?", "Ready. Should I send it?"] {
                try await voice.speak(line)
            }
        }
    }
} catch { print(error.localizedDescription); exit(1) }
