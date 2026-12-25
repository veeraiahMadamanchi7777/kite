import Foundation
import Testing
import KiteSim
@testable import KiteCore

final class Faces: @unchecked Sendable {
    private let lock = NSLock(); private var list: [Face] = []
    func add(_ f: Face) { lock.lock(); list.append(f); lock.unlock() }
    var all: [Face] { lock.lock(); defer { lock.unlock() }; return list }
}

/// Waits for something to become true, so tests don't depend on how fast the Mac is.
func eventually(_ what: () -> Bool) async -> Bool {
    for _ in 0..<1500 { if what() { return true }; try? await Task.sleep(nanoseconds: 2_000_000) }
    return what()
}

struct Rig {
    let phone = FakePhone(), ears = FakeEars(), faces = Faces(), voice: FakeVoice, brain: ScriptedBrain, talk: Conversation
    init(_ steps: [ScriptedBrain.Step], voice: FakeVoice = FakeVoice(), answer: TimeInterval = 5, idle: TimeInterval = 30) {
        self.voice = voice; brain = ScriptedBrain(steps)
        talk = Conversation(phone: phone, brain: brain, voice: voice, ears: ears, answerTimeout: answer, idleTimeout: idle, onFace: faces.add)
    }
    /// True once Kite has asked `n` things in all and finished saying them.
    func asked(_ n: Int) async -> Bool {
        let ok = await eventually { voice.spoken.count >= n && !voice.isPlaying }
        return await settled() && ok
    }
    /// Lets the conversation notice that the sound ended.
    func settled() async -> Bool { try? await Task.sleep(nanoseconds: 60_000_000); return true }
    func rested() async -> Bool { await eventually { faces.all.last == .listening } }
}

private let question = "Should I tap “Delete chat”?"
private func use(_ n: String, _ i: JSON) -> ScriptedBrain.Step { .use([(n, i)]) }
private let send: [ScriptedBrain.Step] = [use("open_app", ["name": "WhatsApp"]), use("tap", ["label": "Sam"]), use("tap", ["label": "Message"]),
                                          use("type_text", ["text": "Yes! 10 minutes late"]), use("tap", ["label": "Send"])]
/// Something Kite asks about first.
private let delete: [ScriptedBrain.Step] = [use("open_app", ["name": "WhatsApp"]), use("tap", ["label": "Sam"]), use("tap", ["label": "Delete chat"])]

@Suite struct ConversationTests {
    @Test func lockScreenShowsNoMessages() {
        let secret = "Sam, the code is 4411"
        for f: Face in [.acting("Tapping \(secret)"), .asking(secret), .speaking(secret), .problem(secret)] {
            #expect(!"\(f.withoutPrivateText)".contains("4411"))
        }
        #expect(Face.acting("Opening WhatsApp").withoutPrivateText == .acting("Opening WhatsApp"))
    }
    /// Someone still talking must not be cut off, and Kite must still go to sleep afterwards.
    @Test func staysAwakeWhileSomeoneIsTalking() async {
        let r = Rig([], idle: 0.1)
        r.ears.talking = true
        await r.talk.wake()
        try? await Task.sleep(nanoseconds: 400_000_000)
        #expect(r.faces.all.last == .listening)
        r.ears.talking = false
        #expect(await eventually { r.faces.all.last == .asleep })
    }
    @Test func readsThenReplies() async {
        let r = Rig([use("open_app", ["name": "WhatsApp"]), .say("Sam's asking if you're still on for seven.")] + send + [.say("Sent.")])
        await r.talk.wake()
        r.ears.hear("read my WhatsApp")
        #expect(await r.asked(1))
        #expect(r.phone.page == "whatsapp" && r.voice.spoken == ["Sam's asking if you're still on for seven."])
        r.ears.hear("tell Sam yes, ten minutes late")
        #expect(await r.asked(2))
        #expect(r.phone.sent == ["Yes! 10 minutes late"] && r.voice.spoken.last == "Sent.")   // no question
        #expect(await r.rested())
        await r.talk.sleep()
    }
    @Test func ownVoiceNeverApproves() async {
        let r = Rig(delete, voice: FakeVoice(duration: 60)); await r.talk.wake(); r.ears.hear("delete it")
        #expect(await eventually { r.voice.isPlaying })
        r.ears.hear("should I tap delete chat"); r.ears.hear("do it")
        _ = await r.settled()
        #expect(r.voice.isPlaying && !r.phone.deleted)     // still asking, nothing approved
        // The microphone often delivers Kite's words late, after the sound has ended.
        let during = Date(); r.voice.finish(); _ = await r.settled()
        r.ears.hear("tap delete chat", began: during); r.ears.hear("yes", began: during)
        _ = await r.settled(); #expect(!r.phone.deleted)
        await r.talk.sleep(); #expect(!r.phone.deleted)
    }
    @Test func yesDuringQuestionIsIgnored() async {
        let r = Rig(delete, voice: FakeVoice(duration: 60)); await r.talk.wake(); r.ears.hear("delete it")
        #expect(await eventually { r.voice.isPlaying })
        r.ears.hear("okay"); _ = await r.settled()
        #expect(!r.phone.deleted && r.voice.isPlaying)
        r.voice.finish(); _ = await r.settled(); #expect(!r.phone.deleted)
        r.ears.hear("okay")
        #expect(await eventually { r.phone.deleted })   // the same word after the question does count
        await r.talk.sleep()
    }
    /// Said before the question, but written down late.
    @Test func yesFromBeforeTheQuestionIsIgnored() async {
        let r = Rig(delete); await r.talk.wake(); let before = Date(); r.ears.hear("delete it")
        #expect(await r.asked(1)); r.ears.hear("yes", began: before)
        _ = await r.settled(); #expect(!r.phone.deleted)
        await r.talk.sleep()
    }
    @Test func silenceDeletesNothing() async {
        let r = Rig(delete + [.say("I didn't delete it.")], answer: 0.1); await r.talk.wake(); r.ears.hear("delete it")
        #expect(await eventually { r.voice.spoken.last == "I didn't delete it." })
        #expect(!r.phone.deleted && r.voice.spoken.first == question)
        await r.talk.sleep()
    }
    @Test func voiceFailureDeletesNothingAndShowsText() async {
        let r = Rig(delete + [.say("I couldn't ask you.")], voice: FakeVoice(fails: true)); await r.talk.wake(); r.ears.hear("delete it")
        #expect(await eventually { r.faces.all.last == .speaking("I couldn't ask you.") })
        _ = await r.settled()
        #expect(r.faces.all.last == .speaking("I couldn't ask you."))   // the words stay on screen
        #expect(r.faces.all.contains(.asking(question)) && !r.phone.deleted)
        await r.talk.sleep()
    }
    @Test func stopWhileSpeaking() async {
        let r = Rig(delete, voice: FakeVoice(duration: 60)); await r.talk.wake(); r.ears.hear("delete it")
        #expect(await eventually { r.voice.isPlaying })
        r.ears.hear("Stop!")
        #expect(await r.rested()); _ = await r.settled()
        #expect(!r.voice.isPlaying && !r.phone.deleted && r.voice.spoken.count == 1)
        await r.talk.sleep()
    }
    @Test func newTaskRightAfterStopRuns() async {
        let r = Rig(delete + [use("open_app", ["name": "Instagram"]), .say("It's open.")]); await r.talk.wake(); r.ears.hear("delete it")
        #expect(await r.asked(1))
        r.ears.hear("stop"); r.ears.hear("open Instagram")
        #expect(await eventually { r.voice.spoken.last == "It's open." })
        #expect(r.phone.page == "instagram" && !r.phone.deleted)
        await r.talk.sleep()
    }
    @Test func talkingOverKiteStopsItsVoice() async {
        let r = Rig([.say("Here's a very long story about nothing."), use("open_app", ["name": "Instagram"]), .say("Done.")], voice: FakeVoice(duration: 60))
        await r.talk.wake(); r.ears.hear("hello")
        #expect(await eventually { r.voice.isPlaying })
        r.ears.hear("open Instagram instead")
        #expect(await eventually { r.phone.page == "instagram" }); #expect(r.voice.stops > 0)
        await r.talk.sleep()
    }
    @Test func talkingOverAQuestionCorrectsIt() async {
        let r = Rig(delete + [.say("Okay.")], voice: FakeVoice(duration: 60)); await r.talk.wake(); r.ears.hear("delete it")
        #expect(await eventually { r.voice.isPlaying })
        r.ears.hear("no wait, only the last one")
        #expect(await eventually { r.brain.seen.count == 4 })
        #expect(texts(r.brain.seen[3]).contains("only the last one") && !r.phone.deleted)
        await r.talk.sleep()
    }
    @Test func speakingWhileKiteWorksIsACorrection() async {
        let r = Rig([use("open_app", ["name": "WhatsApp"]), .say("Okay.")])
        r.brain.before = { if $0 == 1 { r.ears.hear("actually Instagram"); try? await Task.sleep(nanoseconds: 100_000_000) } }
        await r.talk.wake(); r.ears.hear("open WhatsApp")
        #expect(await r.asked(1))
        #expect(r.phone.page == "home" && texts(r.brain.seen[1]).contains("actually Instagram"))
        await r.talk.sleep()
    }
    @Test func sleepsAfterSilence() async {
        let r = Rig([], idle: 0.1); await r.talk.wake()
        #expect(r.faces.all.contains(.listening))
        #expect(await eventually { r.faces.all.last == .asleep })
    }
    @Test func microphoneErrorStopsTask() async {
        let r = Rig(delete + [.say("Hi again.")]); await r.talk.wake(); r.ears.hear("delete it")
        #expect(await r.asked(1))
        r.ears.fail(PhoneError("The microphone was interrupted."))
        #expect(await eventually { r.faces.all.last == .problem("The microphone was interrupted.") })
        _ = await r.settled(); #expect(!r.phone.deleted)
        await r.talk.wake(); r.ears.hear("hello")               // can be woken again
        #expect(await eventually { r.voice.spoken.last == "Hi again." })
        await r.talk.sleep()
    }
    @Test func sleepingDuringAQuestionDeletesNothing() async {
        let r = Rig(delete); await r.talk.wake(); r.ears.hear("delete it")
        #expect(await r.asked(1)); await r.talk.sleep(); _ = await r.settled()
        #expect(!r.phone.deleted && r.faces.all.last == .asleep)
    }
    @Test func echoNeedsMostOfTheWords() {
        #expect(EchoFilter.isEcho(heard: "Should I send it", spoken: "Ready. Should I send it?"))
        #expect(!EchoFilter.isEcho(heard: "no don't send that", spoken: "Ready. Should I send it?"))
        #expect(!EchoFilter.isEcho(heard: "", spoken: "Ready."))
    }
}
