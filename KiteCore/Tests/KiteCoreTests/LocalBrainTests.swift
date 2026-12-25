import Foundation
import Testing
import KiteSim
@testable import KiteCore

/// Understands exactly what the test says it does.
struct FakeMind: Mind {
    var orders: [Order] = [], picks: Int?
    private let n = Counter()
    final class Counter: @unchecked Sendable { var asked = 0 }
    init(_ orders: Order..., picks: Int? = nil) { self.orders = orders; self.picks = picks }
    var asked: Int { n.asked }
    func understand(_ said: String) async throws -> Order { defer { n.asked += 1 }; return orders[min(n.asked, orders.count - 1)] }
    func answer(_ q: String, screen: String) async throws -> String { "Read: " + screen }
    func pick(_ r: String, from items: [String]) async throws -> Int? { picks }
}

/// One fixed screen after another, moving on with every tap.
final class ScreensPhone: PhoneControl, @unchecked Sendable {
    var screens: [String], log: [String] = []
    init(_ s: String...) { screens = s }
    func call(_ m: String, _ p: JSON) async throws -> JSON {
        if m != "page_source" { log.append(m + (p["text"].map { " \($0)" } ?? "") + (p["y"].map { " \($0)" } ?? "")) }
        if m == "tap", screens.count > 1 { screens.removeFirst() }
        if m == "resolve_app" { return ["apps": [["name": p["text"] ?? "", "bundle_id": "a"] as JSON]] }
        if m == "find_element" { return ["ref": "r", "label": p["element_id"] ?? "", "element_type": "Button"] }
        return m == "page_source" ? ["source": screens[0]] : [:]
    }
}

@Suite struct LocalBrainTests {
    private func run(_ said: String, _ phone: PhoneControl, _ mind: FakeMind, answers: [String] = []) async -> (said: String, asked: [String]) {
        var asked: [String] = [], left = answers
        let k = KiteAgent(phone: phone, brain: LocalBrain(mind: mind, wait: .zero)) { asked.append($0); return left.isEmpty ? "" : left.removeFirst() }
        return (await k.run(said), asked)
    }
    @Test func sendsToTheRightPersonWithoutAsking() async {
        let p = FakePhone(), r = await run("tell Sam yes, ten minutes late", p, FakeMind(Order(.sendMessage, person: "Sam", words: "Yes, ten minutes late")))
        #expect(p.sent == ["Yes, ten minutes late"] && r.said == "Sent." && r.asked.isEmpty)
    }
    @Test func simpleCommandsNeedNoModel() async {
        let p = FakePhone(), m = FakeMind(Order(.chat))
        #expect(await run("Hey Kite, can you open Instagram please", p, m).said == "Done."); #expect(p.page == "instagram")
        #expect(await run("Okay, scroll now.", p, m).said == ""); #expect(await run("next reel", p, m).said == "")
        #expect(p.scrolls == 2 && m.asked == 0)
        #expect(Order.plain("open WhatsApp and text Sam") == nil && Order.plain("open the chat with Sam") == nil)
    }
    @Test func lostTapIsRepeated() async {
        let list = "Cell, label: 'Amma, Ok, 9:14 AM', {{0, 200}, {402, 60}}", chat = "NavigationBar, label: 'Amma', {{0, 60}, {402, 44}}\nTextView, label: 'Message', {{40, 800}, {300, 34}}\nButton, label: 'Send', {{360, 800}, {34, 34}}"
        let r = await run("tell Amma hi", ScreensPhone(list, list, chat), FakeMind(Order(.sendMessage, person: "Amma", words: "hi")))
        #expect(r.said == "Sent.")
    }
    @Test func readsTheNewestMessage() async {
        let p = ScreensPhone("Cell, label: 'Amma, Bring the blue bag, 9:14 AM', {{0, 200}, {402, 60}}", """
            NavigationBar, label: 'Amma', {{0, 60}, {402, 44}}
            StaticText, label: 'Did you eat?', {{20, 500}, {200, 30}}
            StaticText, label: 'Bring the blue bag also', {{20, 700}, {200, 30}}
            StaticText, label: '9:41 PM', {{180, 725}, {40, 12}}
            TextView, label: 'Message', {{40, 800}, {300, 34}}
            Button, label: 'Camera', {{350, 800}, {34, 34}}
            """)
        let r = await run("check the recent message from Amma", p, FakeMind(Order(.readMessages, person: "Amma")))
        #expect(r.said == "The last message says: Bring the blue bag also")
    }
    @Test func answersAreOneLine() {
        #expect(LocalBrain.oneLine("Amma asked if you ate. She also wants the blue bag. Shall I reply?") == "Amma asked if you ate.")
        #expect(LocalBrain.oneLine(String(repeating: "word ", count: 90)).split(separator: " ").count == 25)
    }
    @Test func readsAChat() async {
        let r = await run("what did Sam say", FakePhone(), FakeMind(Order(.readMessages, app: "WhatsApp", person: "Sam")))
        #expect(r.said.contains("Read: Sam, online"))
    }
    @Test func neverSendsToSomeoneElse() async {
        // Nobody by that name.
        let p = FakePhone(); var r = await run("tell Ravi hi", p, FakeMind(Order(.sendMessage, person: "Ravi", words: "hi")))
        #expect(p.sent.isEmpty && r.said == "I don't see Ravi in WhatsApp.")
        // The tap opened another chat.
        let list = "Cell, label: 'Amma, Ok, 9:14 AM', {{0, 200}, {402, 60}}", other = "NavigationBar, label: 'Arjun', {{0, 60}, {402, 44}}\nTextView, label: 'Message', {{40, 800}, {300, 34}}"
        let q = ScreensPhone(list, other); r = await run("tell Amma hi", q, FakeMind(Order(.sendMessage, person: "Amma", words: "hi")))
        #expect(!q.log.contains { $0.hasPrefix("type") } && r.said == "I couldn't open Amma's chat.")
    }
    private let mamas = "Cell, label: 'Kiran Mama, Ok, 9:14 AM', {{0, 200}, {402, 60}}\nCell, label: 'Arjun Mama, Hi, 9:10 AM', {{0, 260}, {402, 60}}"
    @Test func asksWhichPersonOnlyWhenUnsure() async {
        let chat = "NavigationBar, label: 'Arjun Mama', {{0, 60}, {402, 44}}\nTextView, label: 'Message', {{40, 800}, {300, 34}}\nButton, label: 'Send', {{360, 800}, {34, 34}}"
        let p = ScreensPhone(mamas, chat); let r = await run("tell mama hi", p, FakeMind(Order(.sendMessage, person: "Mama", words: "hi")), answers: ["Arjun"])
        #expect(r.asked == ["Which one: Kiran Mama or Arjun Mama?"] && r.said == "Sent." && p.log.contains("tap 290.0") && p.log.contains("type Hi"))
        let no = ScreensPhone(mamas); let s = await run("tell Kiran hi", no, FakeMind(Order(.sendMessage, person: "Kiran", words: "hi")), answers: ["no"])
        #expect(s.asked == ["Do you mean Kiran Mama?"] && s.said == "Okay, I left it." && !no.log.contains { $0.hasPrefix("tap") })
    }
    @Test func misheardNameIsChecked() async {
        let p = ScreensPhone("Cell, label: 'Amma, Ok, 9:14 AM', {{0, 200}, {402, 60}}")
        let r = await run("tell Ama hi", p, FakeMind(Order(.sendMessage, person: "Ama", words: "hi")), answers: ["no"])
        #expect(r.asked == ["Do you mean Amma?"])
    }
    @Test func inventedNamesAreDropped() {
        #expect(LocalBrain.checked(Order(.sendMessage, app: "Instagram", person: "John", words: "hi"), ["say hi"]) == Order(.sendMessage, words: "hi"))
        #expect(LocalBrain.checked(Order(.openApp, app: "WhatsApp", person: "Amma"), ["open whats app for Ama"]) == Order(.openApp, app: "WhatsApp", person: "Amma"))
    }
    @Test func smallModelSlipsArePutRight() {
        #expect(LocalBrain.checked(Order(.openApp, app: "first video"), ["open the first video"]) == Order(.tap, words: "first video"))
        #expect(LocalBrain.checked(Order(.sendMessage, person: "Arjun", words: "share this"), ["share this with Arjun"]) == Order(.tap, words: "share"))
        #expect(LocalBrain.checked(Order(.sendMessage, person: "Ravi", words: "Is he coming tomorrow"), ["ask Ravi if he's coming tomorrow"]).words == "Are you coming tomorrow")
    }
    @Test func messagesKeepTheUsersOwnWords() {
        #expect(Order.message("Tell Sam yes, ten minutes late", person: "Sam") == "Yes, ten minutes late")
        #expect(Order.message("send a message to Arjun Mama on WhatsApp saying I'll call you tonight", person: "Arjun Mama", app: "WhatsApp") == "I'll call you tonight")
        #expect(Order.message("tell Amma I'm home on WhatsApp", person: "Amma", app: "WhatsApp") == "I'm home")
        #expect(Order.message("text my sister happy birthday", person: "sister") == "Happy birthday")
        #expect(Order.message("tell him I'm busy right now") == "I'm busy right now" && Order.message("reply okay thanks") == "Okay thanks")
        #expect(Order.message("reply to Amma okay") == nil && Order.message("what did he reply") == nil && Order.message("ask Ravi if he's coming", person: "Ravi") == nil)
    }
    @Test func correctionIsFollowed() async {
        let p = FakePhone(), b = LocalBrain(mind: FakeMind(Order(.chat)), wait: .zero); var k: KiteAgent!
        let hook = HookPhone(); hook.hook = { m, _ in if m == "resolve_app", hook.inner.page == "home" { await k.hear("open Instagram") } }
        k = KiteAgent(phone: hook, brain: b) { _ in "" }
        _ = await k.run("open WhatsApp"); #expect(hook.inner.page == "instagram"); _ = p
    }
    @Test func deletingStillAsks() async {
        let p = FakePhone(page: "sam"), r = await run("delete this chat", p, FakeMind(Order(.tap, words: "delete chat")), answers: ["no"])
        #expect(!p.deleted && r.asked == ["Should I tap “Delete chat”?"])
    }
}

/// The real model, where there is one.
@Suite(.enabled(if: AppleMind.problem == nil), .serialized) struct AppleMindTests {
    @Test(.timeLimit(.minutes(2))) func understandsEverydayRequests() async throws {
        let cases: [(String, Order.Job, String, String, String)] = [
            ("Can you open WhatsApp and check the recent message from Amma", .readMessages, "whatsapp", "amma", ""),
            ("Tell Sam yes, ten minutes late", .sendMessage, "", "sam", "yes ten minutes late"),
            ("send a message to Arjun Mama on WhatsApp saying I'll call you tonight", .sendMessage, "whatsapp", "arjun mama", "i ll call you tonight"),
            ("text my sister happy birthday", .sendMessage, "", "sister", "happy birthday"),
            ("Can you open Google Maps? And, uh,", .openApp, "google maps", "", ""),
            ("Can you scroll? I want to see the reels, right? Start scrolling one by one", .scrollDown, "", "", ""),
            ("search for biryani places on Google Maps", .search, "google maps", "", "biryani places"),
            ("call Amma on WhatsApp", .call, "whatsapp", "amma", ""),
            ("Hey Kite, how are you doing?", .chat, "", "", ""),
            ("what's on my screen", .readMessages, "", "", ""),
            ("bookmark this post", .tap, "", "", "bookmark"),
        ]
        var wrong: [String] = []
        for c in cases {
            let o = LocalBrain.checked(try await AppleMind().understand(c.0), [c.0]), p = { (s: String) in SafetyGate.words(s).joined(separator: " ") }
            let words = c.1 == .sendMessage || c.1 == .search ? p(o.words) : c.4
            if o.job != c.1 || p(o.app) != c.2 || !p(o.person).hasSuffix(c.3) || words != c.4 { wrong.append("\(c.0) → \(o)") }
        }
        #expect(wrong.isEmpty, "\(wrong.joined(separator: "\n"))")
    }
}
