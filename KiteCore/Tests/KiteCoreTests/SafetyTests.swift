import Foundation
import Testing
import KiteSim
@testable import KiteCore

func ms(_ n: UInt64) async { try? await Task.sleep(nanoseconds: n * 1_000_000) }
final class HookPhone: PhoneControl, @unchecked Sendable {
    let inner = FakePhone(); var hook: ((String, JSON) async throws -> Void)?
    func call(_ m: String, _ p: JSON) async throws -> JSON { try await hook?(m, p); return try await inner.call(m, p) }
}
final class SlowEars: SpeechInput, @unchecked Sendable {
    var isHearing: Bool { false }
    var on = false, starts = 0; let startDelay: UInt64, stopDelay: UInt64
    var c: AsyncThrowingStream<Utterance, Error>.Continuation?
    init(_ a: UInt64, _ b: UInt64) { startDelay = a; stopDelay = b }
    func start() async throws -> AsyncThrowingStream<Utterance, Error> {
        await ms(startDelay); on = true; starts += 1
        let (s, k) = AsyncThrowingStream<Utterance, Error>.makeStream(); c = k; return s }
    func stop() async { await ms(stopDelay); on = false; c?.finish() }
}
final class HungVoice: SpeechOutput, @unchecked Sendable {
    var n = 0
    func speak(_ t: String) async throws { n += 1; if n == 1 { await withUnsafeContinuation { (_: UnsafeContinuation<Void, Never>) in } } }
    func stop() async {}
}
/// Found by review on 25 Dec 2026. Each of these once went wrong.
@Suite struct SafetyTests {
    @Test func failedStepThenRestOfBatch() async {
        let p = FakePhone(page: "sam"); var qs: [String] = []
        let a = KiteAgent(phone: p, brain: ScriptedBrain([.use([("tap", ["label": "Priya"]), ("tap", ["label": "Message"]), ("type_text", ["text": "love you"]), ("tap", ["label": "Send"])])]), ask: { qs.append($0); return "yes" })
        _ = await a.run("tell Priya love you"); #expect(p.sent.isEmpty, "Sam got \(p.sent), asked \(qs)")
    }
    @Test func staleScreenPassword() async throws {
        let p = FakePhone(page: "whatsapp")
        let a = KiteAgent(phone: p, brain: ScriptedBrain([.use([("read_screen", [:])]), .say("ok"), .use([("type_text", ["text": "hunter2"])])]), ask: { _ in "" })
        _ = await a.run("read"); _ = try await p.call("launch_app", ["bundle_id": "test.bank"])
        _ = await a.run("type"); #expect(p.input.isEmpty, "typed \(p.input) on \(p.page)")
    }
    @Test func failedReadInBatchPassword() async {
        let p = HookPhone(); var opened = false
        p.hook = { m, _ in if m == "launch_app" { opened = true } else if m == "page_source", opened { opened = false; throw PhoneError("timeout") } }
        let a = KiteAgent(phone: p, brain: ScriptedBrain([.use([("read_screen", [:]), ("open_app", ["name": "bank"]), ("type_text", ["text": "hunter2"])])]), ask: { _ in "" })
        _ = await a.run("x"); #expect(p.inner.input.isEmpty, "typed \(p.inner.input) on \(p.inner.page)")
    }
    @Test func oldDraftIsNeverSentAlong() async throws {
        let p = FakePhone(page: "whatsapp"); let b = ScriptedBrain([.use([("type_text", ["text": "milk"]), ("tap", ["label": "Send"])])])
        _ = try await p.call("type", ["text": "I quit", "clear": true]); _ = try await p.call("launch_app", ["bundle_id": "net.whatsapp.WhatsApp"]); _ = try await p.call("tap", ["ref": "Sam,"])
        _ = await KiteAgent(phone: p, brain: b, ask: { _ in "yes" }).run("tell Sam milk")
        #expect(p.sent.isEmpty && texts(b.seen[1]).contains("I quitmilk"), "sent \(p.sent)")
    }
    @Test func correctionJustBeforeSendingHoldsIt() async {
        let p = HookPhone(), ears = FakeEars(), v = FakeVoice()
        p.hook = { m, q in if m == "find_element", q["element_id"] as? String == "Send" { ears.hear("make it fifteen"); await ms(60) } }
        _ = try? await p.inner.call("launch_app", ["bundle_id": "net.whatsapp.WhatsApp"]); _ = try? await p.inner.call("tap", ["ref": "Sam,"])
        let t = Conversation(phone: p, brain: ScriptedBrain([.use([("type_text", ["text": "ten"]), ("tap", ["label": "Send"])])]), voice: v, ears: ears, onFace: { _ in })
        await t.wake(); ears.hear("tell Sam ten")
        _ = await eventually { v.spoken.count == 1 && !v.isPlaying }; await ms(60)
        #expect(p.inner.sent.isEmpty, "sent \(p.inner.sent)"); await t.sleep()
    }
    @Test func micLeftOnAfterSleepDuringStart() async {
        let e = SlowEars(150, 0), t = Conversation(phone: FakePhone(), brain: ScriptedBrain([]), voice: FakeVoice(), ears: e, onFace: { _ in })
        async let w: Void = t.wake(); await ms(40); await t.sleep(); await w; await ms(50); #expect(!e.on)
    }
    @Test func wakeDuringEnd() async {
        let e = SlowEars(0, 150), f = Faces(), t = Conversation(phone: FakePhone(), brain: ScriptedBrain([]), voice: FakeVoice(), ears: e, onFace: f.add)
        await t.wake(); async let s: Void = t.sleep(); await ms(40); await t.wake(); await s; await ms(250)
        #expect(e.on && f.all.last == .listening, "faces \(f.all), mic \(e.on)")
    }
    @Test func hungVoiceDoesNotBlockKite() async {
        let p = FakePhone(page: "sam"), e = FakeEars(), v = HungVoice(), f = Faces()
        let steps: [ScriptedBrain.Step] = [.use([("tap", ["label": "Delete chat"])]), .say("I couldn't ask."), .use([("open_app", ["name": "Instagram"])])]
        let t = Conversation(phone: p, brain: ScriptedBrain(steps), voice: v, ears: e, answerTimeout: 0.1, voiceTimeout: 0.1, onFace: f.add)
        await t.wake(); e.hear("delete")
        #expect(await eventually { f.all.contains(.speaking("I couldn't ask.")) }); #expect(!p.deleted)
        e.hear("stop"); e.hear("open Instagram")
        #expect(await eventually { p.page == "instagram" }); await t.sleep()
    }
    @Test func stopFreesAHungVoice() async {
        let p = FakePhone(page: "sam"), e = FakeEars(), v = HungVoice()
        let t = Conversation(phone: p, brain: ScriptedBrain([.use([("tap", ["label": "Delete chat"])]), .use([("open_app", ["name": "Instagram"])])]), voice: v, ears: e, voiceTimeout: 60, onFace: { _ in })
        await t.wake(); e.hear("delete"); #expect(await eventually { v.n == 1 })
        e.hear("stop"); e.hear("open Instagram")
        #expect(await eventually { p.page == "instagram" }); #expect(!p.deleted); await t.sleep()
    }
    @Test func noCancelsTheStepsAfterIt() async {
        let p = FakePhone(page: "sam"), b = ScriptedBrain([.use([("tap", ["label": "Delete chat"]), ("open_app", ["name": "Instagram"])])]); let (k, _) = kite(p, b)
        _ = await k.run("x"); #expect(p.page == "sam" && !p.deleted)
        #expect(texts(b.seen[1]).contains("an earlier step"))
    }
    @Test func newlineInsideTextNeverReachesThePhone() async {
        let p = HookPhone(); var typed: [String] = []
        p.hook = { m, q in if m == "type" { typed.append(q["text"] as? String ?? "") } }
        let k = KiteAgent(phone: p, brain: ScriptedBrain([.use([("type_text", ["text": "one\ntwo\r\nthree\u{2028}"])])])) { _ in "no" }
        _ = await k.run("x"); #expect(typed == ["one two three", ""])   // the empty one presses Return
    }
    /// Told "failed", Claude might do it a second time.
    @Test func doneButUnreadableIsNotCalledFailed() async {
        let p = HookPhone(); var opened = false
        p.hook = { m, _ in if m == "launch_app" { opened = true } else if m == "page_source", opened { throw PhoneError("timeout") } }
        let b = ScriptedBrain([.use([("open_app", ["name": "WhatsApp"]), ("go_home", [:])])])
        _ = await KiteAgent(phone: p, brain: b) { _ in "" }.run("x")
        #expect(texts(b.seen[1]).contains("Done, but") && !texts(b.seen[1]).contains("Failed")); #expect(p.inner.page == "whatsapp")
    }
    @Test func waitAfterYesStillCounts() async {
        let p = FakePhone(page: "sam"); var agent: KiteAgent!
        agent = KiteAgent(phone: p, brain: ScriptedBrain([.use([("tap", ["label": "Delete chat"])])])) { _ in await agent.hear("wait, not yet"); return "yes" }
        _ = await agent.run("x"); #expect(!p.deleted)
    }
    @Test func taskStoppedBeforeItBeganNeverRuns() async {
        let p = FakePhone(), k = KiteAgent(phone: p, brain: ScriptedBrain([.use([("open_app", ["name": "WhatsApp"])])])) { _ in "" }
        await k.stop(through: 1); _ = await k.run("x", id: 1); #expect(p.log.isEmpty)
        _ = await k.run("x", id: 2); #expect(p.page == "whatsapp")
    }
    @Test func wordsSaidWhileOldTaskEndsAreKept() async {
        let e = FakeEars(), b = ScriptedBrain([.say("a"), .say("b"), .say("c")])
        b.before = { n in if n == 1 { await Task.detached { await ms(200) }.value } }
        let t = Conversation(phone: FakePhone(), brain: b, voice: FakeVoice(), ears: e, onFace: { _ in })
        await t.wake(); e.hear("first"); await ms(50); e.hear("stop"); e.hear("open Instagram"); e.hear("no, WhatsApp"); await ms(600)
        let all = b.seen.map { "\($0)" }.joined(); #expect(all.contains("Instagram")); #expect(all.contains("no, WhatsApp")); await t.sleep()
    }
}
