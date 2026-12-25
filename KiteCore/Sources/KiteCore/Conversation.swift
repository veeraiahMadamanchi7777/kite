import Foundation

public enum Face: Codable, Hashable, Sendable {
    case asleep, listening, thinking, acting(String), asking(String), speaking(String), problem(String)

    /// The same face without anything private, for the Lock Screen and Dynamic Island.
    /// A button's label can hold a whole message, so taps aren't named.
    public var withoutPrivateText: Face {
        switch self {
        case .asleep, .listening, .thinking: self
        case .acting(let step): .acting(step.hasPrefix("Tapping") ? "Tapping" : step)
        case .asking: .asking("Kite has a question")
        case .speaking: .speaking("Speaking")
        case .problem: .problem("Open Kite to see what happened")
        }
    }
}

/// Decides what each thing heard means: a new task, an answer, a correction, stop, or Kite's own voice.
public actor Conversation {
    private struct Spoken { let text: String, began: Date; var ended: Date? }
    private struct Question { let id: Int; var endedAt: Date?, answer: String?, waiter: CheckedContinuation<String, Never>? }

    private let phone: PhoneControl, brain: Brain, voice: SpeechOutput, ears: SpeechInput
    private let answerTimeout: TimeInterval, idleTimeout: TimeInterval, voiceTimeout: TimeInterval, onFace: (Face) -> Void
    private lazy var agent = KiteAgent(phone: phone, brain: brain, onState: { [onFace] in
        switch $0 {
        case .thinking: onFace(.thinking)
        case .acting(let step): onFace(.acting(step))
        case .asking, .done, .idle: break   // the conversation shows these itself
        }
    }, ask: { [weak self] q in await self?.ask(q) ?? "" })

    private var session = 0, awake = false      // a new session for every wake, so late events are ignored
    private var task: Task<Void, Never>?, taskID = 0, working = false
    private var early: [String] = []            // said before the agent could take it
    private var listening: Task<Void, Never>?, idle: Task<Void, Never>?
    private var microphone: Task<Void, Never>?  // turning it on and off happens strictly in order
    private var question: Question?, questions = 0
    private var last: Spoken?, speech: CheckedContinuation<Bool, Never>?, speeches = 0

    public init(phone: PhoneControl, brain: Brain, voice: SpeechOutput, ears: SpeechInput, answerTimeout: TimeInterval = 20,
                idleTimeout: TimeInterval = 8, voiceTimeout: TimeInterval = 10, onFace: @escaping (Face) -> Void) {
        self.phone = phone; self.brain = brain; self.voice = voice; self.ears = ears
        self.answerTimeout = answerTimeout; self.idleTimeout = idleTimeout; self.voiceTimeout = voiceTimeout; self.onFace = onFace
    }

    // MARK: - Waking and sleeping

    public func wake() async {
        guard !awake else { return }
        awake = true; session += 1
        let now = session, before = microphone
        let opening = Task { await before?.value; await self.open(now) }
        microphone = opening
        await opening.value
    }

    private func open(_ s: Int) async {
        guard awake, s == session else { return }
        do {
            let heard = try await ears.start()
            guard awake, s == session else { return }   // put to sleep meanwhile: that is waiting to turn the microphone off
            listening = Task {
                do {
                    for try await u in heard { await self.hear(u, s) }
                    await self.end(s, .asleep)
                } catch { await self.end(s, .problem(error.localizedDescription)) }
            }
            rest()
        } catch {
            guard awake, s == session else { return }
            awake = false; onFace(.problem(error.localizedDescription))
        }
    }

    public func sleep() async { await end(session, .asleep) }

    private func end(_ s: Int, _ face: Face) async {
        guard awake, s == session else { return }
        awake = false
        idle?.cancel(); listening?.cancel()
        let before = microphone
        let closing = Task {
            await self.stopTask()
            self.onFace(face)
            await before?.value
            await self.ears.stop()
        }
        microphone = closing
        await closing.value
    }

    private func rest() {
        onFace(.listening); startIdleTimer()
    }

    private func startIdleTimer() {
        idle?.cancel()
        let now = session, wait = idleTimeout
        idle = Task {
            do { try await self.quiet(for: wait) } catch { return }
            await self.end(now, .asleep)
        }
    }

    /// Waits this long, and then until nobody is in the middle of a phrase.
    private func quiet(for wait: TimeInterval) async throws {
        try await Task.sleep(nanoseconds: UInt64(wait * 1e9))
        while await ears.isHearing { try await Task.sleep(nanoseconds: 100_000_000) }
    }

    // MARK: - Hearing

    private func hear(_ u: Utterance, _ s: Int) async {
        guard awake, s == session, !SafetyGate.words(u.text).isEmpty else { return }
        if SafetyGate.isStop(u.text) {
            await stopTask()
            if awake, s == session { rest() }
            return
        }
        if let l = last, u.startedAt >= l.began, u.startedAt <= (l.ended?.addingTimeInterval(0.3) ?? .distantFuture),
           EchoFilter.isEcho(heard: u.text, spoken: l.text) { return }
        let duringSpeech = last.map { u.startedAt >= $0.began && u.startedAt < ($0.ended ?? .distantFuture) } ?? false
        let yes = SafetyGate.isYes(u.text)
        if duringSpeech, yes { return }

        if let q = question, q.answer == nil {
            // A yes counts only if it began after the whole question was heard.
            if yes, u.startedAt < (q.endedAt ?? .distantFuture) { return }
            answer(q.id, u.text)
            if q.endedAt == nil { await voice.stop() }
        } else if working {
            let id = taskID
            if !(await agent.hear(u.text)), isCurrent(id) { early.append(u.text) }
        } else {
            start(u.text)
            if duringSpeech { await voice.stop() }
        }
    }

    // MARK: - Tasks

    private func start(_ request: String) {
        idle?.cancel()
        taskID += 1; working = true
        let id = taskID, before = task
        onFace(.thinking)
        task = Task {
            await before?.value   // the last task must be fully over, or the agent would take this as a correction
            guard self.isCurrent(id) else { return }
            let all = ([request] + self.takeEarly()).joined(separator: "\n")
            await self.finish(id, await self.agent.run(all, id: id))
        }
    }

    private func takeEarly() -> [String] { defer { early = [] }; return early }
    private func isCurrent(_ id: Int) -> Bool { awake && id == taskID }

    private func finish(_ id: Int, _ reply: String) async {
        guard isCurrent(id) else { return }
        working = false
        let missed = takeEarly()
        if !missed.isEmpty { return start(missed.joined(separator: "\n")) }
        let heard = reply.isEmpty ? true : await say(reply, .speaking(reply))
        guard isCurrent(id) else { return }
        // If the voice failed, the words stay on screen.
        if heard { rest() } else { startIdleTimer() }
    }

    /// Ends the voice and the task. The question, if any, is answered "stop", which never approves.
    private func stopTask() async {
        let ended = taskID, talking = speeches
        taskID += 1; working = false; early = []
        if let q = question { answer(q.id, "stop") }
        await agent.stop(through: ended)
        await voice.stop()
        speechOver(talking, true)   // even if the voice is stuck
    }

    // MARK: - Speaking and asking

    /// Returns false if the voice failed, or took far longer than the words need.
    private func say(_ text: String, _ face: Face) async -> Bool {
        onFace(face)
        speeches += 1
        let id = speeches, limit = voiceTimeout + 0.5 * Double(SafetyGate.words(text).count)
        last = Spoken(text: text, began: Date())
        defer { last?.ended = Date() }
        Task {
            do { try await voice.speak(text); self.speechOver(id, true) } catch { self.speechOver(id, false) }
        }
        let timer = Task {
            do { try await Task.sleep(nanoseconds: UInt64(limit * 1e9)) } catch { return }
            await voice.stop()
            self.speechOver(id, false)
        }
        defer { timer.cancel() }
        return await withCheckedContinuation { speech = $0 }
    }

    private func speechOver(_ id: Int, _ heard: Bool) {
        guard id == speeches else { return }
        speech?.resume(returning: heard); speech = nil
    }

    private func ask(_ text: String) async -> String {
        guard awake, working else { return "" }
        questions += 1
        let id = questions, wait = answerTimeout
        question = Question(id: id)
        defer { question = nil }
        let heard = await say(text, .asking(text))
        if let a = question?.answer { return a }
        guard heard else { return "" }   // they never heard it, so there is no answer
        question?.endedAt = last?.ended
        let timer = Task {
            do { try await self.quiet(for: wait) } catch { return }
            self.answer(id, "")
        }
        defer { timer.cancel() }
        return await withCheckedContinuation { question?.waiter = $0 }
    }

    private func answer(_ id: Int, _ text: String) {
        guard question?.id == id, question?.answer == nil else { return }
        question?.answer = text
        question?.waiter?.resume(returning: text)
        question?.waiter = nil
    }
}
