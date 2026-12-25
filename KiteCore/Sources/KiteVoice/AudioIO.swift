import AVFoundation

/// Plays raw sound: 24 kHz, one channel, samples from -1 to 1.
public protocol SoundPlayer: Sendable {
    func play(_ chunks: AsyncThrowingStream<[Float], Error>) async throws   // returns when the sound ends
    func stop() async
}

/// When the microphone started, restarted or was lost: times and events only, never words.
enum SoundLog {
    private static let queue = DispatchQueue(label: "SoundLog")
    static func add(_ event: String) {
        #if os(iOS)
        queue.async {
            let file = URL.cachesDirectory.appending(path: "sound.log")
            let old = (try? String(contentsOf: file, encoding: .utf8)) ?? ""
            try? (old.suffix(4000) + "\(Date().ISO8601Format()) \(event)\n").write(to: file, atomically: true, encoding: .utf8)
        }
        #endif
    }
}

/// One audio engine for the speaker and the microphone, so echo removal can work.
public final class AudioIO: SoundPlayer, Microphone, @unchecked Sendable {
    private let engine = AVAudioEngine(), node = AVAudioPlayerNode()
    private let format = AVAudioFormat(standardFormatWithSampleRate: 24_000, channels: 1)!
    private let lock = NSLock()
    private var turn = 0   // goes up on every play and stop, so old sound can't join new sound
    private var observers: [NSObjectProtocol] = [], mic: AsyncThrowingStream<Captured, Error>.Continuation?

    public init() {
        engine.attach(node)
        engine.connect(node, to: engine.mainMixerNode, format: format)
        // The engine has stopped, so end the sound instead of waiting for it. Headphones unplugged, or another
        // app starting its own sound: listen again. A phone call and similar: the microphone is gone.
        func onStop(_ name: Notification.Name, _ object: Any?, _ next: @escaping @Sendable (AudioIO) -> Void) {
            observers.append(NotificationCenter.default.addObserver(forName: name, object: object, queue: nil) { [weak self] _ in
                DispatchQueue.global().async {
                    guard let self, !self.engine.isRunning else { return }
                    self.halt(); next(self)
                }
            })
        }
        onStop(.AVAudioEngineConfigurationChange, engine) { $0.listenAgain() }
        #if os(iOS)
        onStop(AVAudioSession.interruptionNotification, nil) { SoundLog.add("interrupted"); $0.endListening(EarsError.interrupted) }
        #endif
    }
    deinit { observers.forEach(NotificationCenter.default.removeObserver) }

    // MARK: - Listening

    public func listen() async throws -> AsyncThrowingStream<Captured, Error> {
        guard await AVAudioApplication.requestRecordPermission() else { throw EarsError.notAllowed }
        halt(); endListening()
        #if os(iOS)
        let session = AVAudioSession.sharedInstance()
        try session.setCategory(.playAndRecord, mode: .voiceChat, options: [.defaultToSpeaker, .allowBluetoothHFP, .mixWithOthers])   // or a video would cut Kite off
        try session.setActive(true)
        #endif
        return try lock.withLock {
            let (sound, out) = AsyncThrowingStream<Captured, Error>.makeStream()
            try openMicrophone(out)
            mic = out
            SoundLog.add("listening")
            return sound
        }
    }

    /// Call with the lock held.
    private func openMicrophone(_ out: AsyncThrowingStream<Captured, Error>.Continuation) throws {
        engine.stop()
        let input = engine.inputNode
        if !input.isVoiceProcessingEnabled { try input.setVoiceProcessingEnabled(true) }   // echo removal: only while stopped
        let format = input.outputFormat(forBus: 0)
        guard format.sampleRate > 0, format.channelCount > 0 else { throw EarsError.noMicrophone }
        input.installTap(onBus: 0, bufferSize: 2048, format: format) { b, when in
            let ago = when.isHostTimeValid
                ? AVAudioTime.seconds(forHostTime: mach_absolute_time()) - AVAudioTime.seconds(forHostTime: when.hostTime)
                : Double(b.frameLength) / b.format.sampleRate
            out.yield(Captured(buffer: b, at: Date().addingTimeInterval(-ago)))
        }
        do { try engine.start() } catch { input.removeTap(onBus: 0); throw error }
    }

    /// The same listening goes on. The sound hardware can need a moment to settle.
    private func listenAgain(tries: Int = 5) {
        let problem: Error? = lock.withLock {
            guard let mic, !engine.isRunning else { return nil }
            engine.inputNode.removeTap(onBus: 0)
            do { try openMicrophone(mic); SoundLog.add("listening again"); return nil } catch { return error }
        }
        guard let problem else { return }
        SoundLog.add("could not listen again: \((problem as NSError).code)")
        if tries <= 1 { return endListening(EarsError.interrupted) }
        DispatchQueue.global().asyncAfter(deadline: .now() + 0.3) { self.listenAgain(tries: tries - 1) }
    }

    public func hush() async {
        halt(); endListening()
        #if os(iOS)
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
        #endif
    }

    private func endListening(_ e: Error? = nil) {
        lock.withLock {
            guard let out = mic else { return }
            mic = nil
            engine.inputNode.removeTap(onBus: 0)
            engine.stop()
            out.finish(throwing: e)
        }
    }

    // MARK: - Speaking

    public func play(_ chunks: AsyncThrowingStream<[Float], Error>) async throws {
        let mine = halt()
        do {
            for try await c in chunks where !c.isEmpty { try add(c, mine) }
            try Task.checkCancellation()
            try await finish(mine)
        } catch { halt(ifStill: mine); throw error }
    }

    public func stop() async { halt() }

    /// Silences everything and returns the new turn.
    @discardableResult private func halt(ifStill mine: Int? = nil) -> Int {
        lock.lock(); defer { lock.unlock() }
        if let mine, mine != turn { return turn }
        turn += 1
        node.stop()
        return turn
    }

    private func add(_ s: [Float], _ mine: Int, done: (@Sendable () -> Void)? = nil) throws {
        let b = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(s.count))!
        b.frameLength = b.frameCapacity
        b.floatChannelData![0].update(from: s, count: s.count)
        lock.lock(); defer { lock.unlock() }
        guard mine == turn else { throw CancellationError() }
        if !engine.isRunning { try engine.start() }
        node.scheduleBuffer(b, completionCallbackType: .dataPlayedBack) { _ in done?() }
        if !node.isPlaying { node.play() }
    }

    /// Waits for a last sliver of silence to play. Stopping the player also ends the wait.
    private func finish(_ mine: Int) async throws {
        try await withCheckedThrowingContinuation { (c: CheckedContinuation<Void, Error>) in
            do { try add([Float](repeating: 0, count: 240), mine) { c.resume() } } catch { c.resume(throwing: error) }
        }
        guard lock.withLock({ mine == turn }) else { throw CancellationError() }
    }
}
