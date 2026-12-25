import Foundation
import Testing
import KiteSim
@testable import KiteCore

struct Flashlight: PhoneTool {
    let name = "flashlight", description = "Turn the light on.", properties: JSON = ["on": ["type": "boolean"]], required = ["on"]
    func run(_ input: JSON, _ ctx: StepContext) async throws -> ToolOutcome { .info("Light is \(input["on"] as? Bool == true ? "on" : "off").") }
}

/// A phone where the App Store knows some names and the Home Screen has some icons.
final class AppsPhone: PhoneControl, @unchecked Sendable {
    let store: [(String, String)], icons: [String]; var opened: [String] = [], keyboard = false, typed = "", page = 1, iconPage = 1, screen = "", taps = 0
    init(store: [(String, String)] = [], icons: [String] = []) { self.store = store; self.icons = icons }
    func call(_ m: String, _ p: JSON) async throws -> JSON {
        switch m {
        case "resolve_app": return ["apps": store.map { ["name": $0.0, "bundle_id": $0.1] as JSON }]
        case "launch_app": opened.append(p["bundle_id"] as! String); return [:]
        case "find_element":
            guard let n = p["element_id"] as? String, icons.contains(n) else { throw PhoneError("no element") }
            return ["ref": n, "label": n, "element_type": "Icon", "visibility": page == iconPage ? "in_view" : "offscreen"]
        case "swipe": page += p["direction"] as? String == "left" ? 1 : -1; return [:]
        case "tap": if let r = p["ref"] as? String { opened.append(r) } else { taps += 1; keyboard = true }; return [:]
        case "page_source": return ["source": screen + icons.map { "Other, label: '\($0)', id: 'card:app.\($0):sceneID:app.\($0)-default', {{0, 0}, {402, 874}}" }.joined(separator: "\n"), "keyboard": ["visible": keyboard]]
        case "type": typed = (p["clear"] as? Bool == true ? "" : typed) + (p["text"] as! String); return [:]
        default: return [:]
        }
    }
}

/// The real helper sometimes types the same text twice.
final class DoublingPhone: PhoneControl, @unchecked Sendable {
    let inner = FakePhone(); var doubles = 1
    func call(_ m: String, _ p: JSON) async throws -> JSON {
        if m == "type", doubles > 0 { doubles -= 1; var q = p; q["clear"] = false; _ = try await inner.call(m, p); return try await inner.call(m, q) }
        return try await inner.call(m, p)
    }
}

/// Some fields don't take the helper's fast typing.
final class LosingPhone: PhoneControl, @unchecked Sendable {
    let inner = FakePhone()
    func call(_ m: String, _ p: JSON) async throws -> JSON { m == "type" && p["fast"] as? Bool == true ? [:] : try await inner.call(m, p) }
}

@Suite struct ToolTests {
    private let reply: [ScriptedBrain.Step] = [.use([("open_app", ["name": "WhatsApp"])]), .use([("tap", ["label": "Sam"])]), .use([("tap", ["label": "Message"])]),
                                               .use([("type_text", ["text": "On my way"])]), .use([("tap", ["label": "Send"])]), .say("ok")]
    @Test func textTypedTwiceIsPutRight() async {
        let p = DoublingPhone()
        _ = await KiteAgent(phone: p, brain: ScriptedBrain(reply)) { _ in "no" }.run("x")
        #expect(p.inner.sent == ["On my way"])
    }
    @Test func textThatDidNotLandIsTypedTheSlowWay() async {
        let p = LosingPhone()
        _ = await KiteAgent(phone: p, brain: ScriptedBrain(reply)) { _ in "no" }.run("x")
        #expect(p.inner.sent == ["On my way"])
    }
    @Test func garbledTextIsNeverSent() async {
        let p = DoublingPhone(); p.doubles = 9; let b = ScriptedBrain(reply)
        _ = await KiteAgent(phone: p, brain: b) { _ in "yes" }.run("x")
        #expect(p.inner.sent == [] && texts(b.seen[5]).contains("On my wayOn my way"))
    }
    private func open(_ name: String, _ p: AppsPhone) async -> [String] {
        let b = ScriptedBrain([.use([("open_app", ["name": name])]), .say("ok")])
        _ = await KiteAgent(phone: p, brain: b) { _ in "no" }.run("open it")
        return p.opened
    }
    @Test func opensOnlyTheAppThatWasNamed() async {
        // Real replies from the App Store, 25 Dec 2026.
        #expect(await open("Practice Chat", .init(store: [("HelloTalk - Language Learning", "a"), ("Tandem", "b")])) == [])
        #expect(await open("Settings", .init(store: [("Settings Companion for Phone", "a")], icons: ["Clock", "Settings"])) == ["Settings", "app.Settings"])
        let second = AppsPhone(icons: ["Notes"]); second.iconPage = 3
        #expect(await open("Notes", second) == ["Notes", "app.Notes"] && second.page == 3)
        #expect(await open("gmail", .init(store: [("Spark Mail", "a"), ("Gmail - Email by Google", "b")])) == ["b"])
        #expect(await open("Chrome", .init(store: [("Google Chrome", "a")])) == ["a"])
    }
    /// Many apps don't name their message box, so it can only be tapped by position.
    @Test func namelessFieldNeedsNoQuestion() async {
        let field = "TextField, {{16, 790}, {341, 34}}\n", inside = "Button, label: 'Pay', {{320, 795}, {30, 24}}\n"
        func run(_ screen: String, x: Double = 100) async -> (asked: Int, taps: Int, typed: String) {
            let p = AppsPhone(); p.screen = screen; var asked = 0
            let b = ScriptedBrain([.use([("tap_point", ["x": x, "y": 807.0, "what": "message box"]), ("type_text", ["text": "hi"])]), .say("ok")])
            _ = await KiteAgent(phone: p, brain: b) { _ in asked += 1; return "no" }.run("say hi")
            return (asked, p.taps, p.typed)
        }
        #expect(await run(field) == (0, 1, "hi"))
        #expect(await run(field + "Toolbar, label: 'Toolbar', id: 'Toolbar', {{0, 0}, {402, 874}}\n") == (0, 1, "hi"))   // iOS lists one over the whole screen
        #expect(await run(field + inside, x: 335) == (1, 0, ""))                                          // a button inside the field
        #expect(await run(field, x: 380) == (0, 1, "hi"))                                                 // beside the field
        #expect(await run("StaticText, label: 'Card number', {{16, 760}, {200, 20}}\n" + field) == (0, 1, ""))   // never typed into
        #expect(await run("StaticText, label: 'Card number', {{16, 100}, {200, 20}}\n" + field) == (0, 1, "hi"))  // far away
    }
    @Test func neverTypesWithNoFieldOpen() async {
        for keyboard in [false, true] {
            let p = AppsPhone(); p.keyboard = keyboard
            let b = ScriptedBrain([.use([("type_text", ["text": "hello"])]), .say("ok")])
            _ = await KiteAgent(phone: p, brain: b) { _ in "no" }.run("type hello")
            #expect(p.typed == (keyboard ? "hello" : ""))
        }
    }
    @Test func toolListIsUnchanged() {
        let names = ["open_app", "read_screen", "look", "tap", "tap_point", "type_text", "scroll", "swipe", "go_home", "open_link", "ask_user"]
        #expect(PhoneTools.all.map(\.name) == names)
        #expect(KiteAgent.tools.compactMap { $0["name"] as? String } == names)
        for t in KiteAgent.tools { #expect((t["input_schema"] as? JSON)?["additionalProperties"] as? Bool == false) }
    }
    @Test func customToolCanBeAdded() async {
        let b = ScriptedBrain([.use([("flashlight", ["on": true])]), .say("Done.")])
        let k = KiteAgent(phone: FakePhone(), brain: b, tools: PhoneTools.all + [Flashlight()]) { _ in "no" }
        #expect(await k.run("light on") == "Done.")
        #expect(texts(b.seen[1]).contains("Light is on."))
    }
    @Test func unknownToolIsReported() async {
        let b = ScriptedBrain([.use([("teleport", [:])]), .say("ok")]); let (k, _) = kite(FakePhone(), b)
        _ = await k.run("x")
        #expect(texts(b.seen[1]).contains("There is no tool called teleport."))
    }
}
