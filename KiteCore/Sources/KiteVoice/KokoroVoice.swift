import FluidAudio
import Foundation
import KiteCore

/// A free, human-sounding voice that runs on the device. Nothing Kite says leaves the phone.
/// The first use downloads the voice model from Hugging Face; after that it works offline.
public final class KokoroVoice: SpeechOutput, @unchecked Sendable {
    typealias Sound = AsyncThrowingStream<[Float], Error>
    private let player: SoundPlayer, load: @Sendable () async throws -> Void, sound: @Sendable (String) -> Sound
    private let lock = NSLock()
    private var current: Task<Void, Error>?

    public convenience init(voice: String = "af_heart", player: SoundPlayer) {
        // v3 is the version its makers suggest for iOS 27. The unfolded generator is about 150 MB instead of 700.
        let kokoro = KokoroAneManager(defaultVoice: voice, version: .v3, foldedGenerator: false)
        self.init(player: player, load: { try await kokoro.initialize(prewarm: .stages) }) { text in
            nonisolated(unsafe) var chunks = kokoro.synthesizeStreaming(text: text).makeAsyncIterator()
            return Sound { try await chunks.next()?.samples }
        }
    }

    init(player: SoundPlayer, load: @escaping @Sendable () async throws -> Void = {}, sound: @escaping @Sendable (String) -> Sound) {
        self.player = player; self.load = load; self.sound = sound
    }

    /// Downloads and loads the voice, so the first words aren't late.
    public func prepare() async throws { try await load() }

    /// Throws `CancellationError` if stopped, so a question cut short never counts as heard.
    public func speak(_ text: String) async throws {
        let task = Task { [player, sound] in
            try await player.play(sound(text))
            try Task.checkCancellation()
        }
        replace(with: task)?.cancel()
        try await withTaskCancellationHandler { try await task.value } onCancel: { task.cancel() }
    }

    public func stop() async {
        replace(with: nil)?.cancel()
        await player.stop()
    }

    private func replace(with task: Task<Void, Error>?) -> Task<Void, Error>? {
        lock.lock(); defer { lock.unlock() }
        let old = current; current = task; return old
    }
}
