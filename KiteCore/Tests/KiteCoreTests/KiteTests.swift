import Foundation
import Testing
import KiteSim
@testable import KiteCore

final class Asked: @unchecked Sendable { var questions: [String] = [] }

func kite(_ phone: FakePhone, _ brain: Brain, answers: [String] = []) -> (KiteAgent, Asked) {
    let asked = Asked(); var left = answers
    return (KiteAgent(phone: phone, brain: brain) { q in asked.questions.append(q); return left.isEmpty ? "no" : left.removeFirst() }, asked)
}
func texts(_ m: [JSON]) -> String { (try? JSONSerialization.data(withJSONObject: m)).flatMap { String(data: $0, encoding: .utf8) } ?? "" }

@Suite struct Tasks {
    @Test func readsWhatsApp() async {
        let p = FakePhone(), b = ScriptedBrain([.use([("open_app", ["name": "WhatsApp"])]), .say("Sam asks about seven.")])
        let (k, asked) = kite(p, b)
        #expect(await k.run("read my WhatsApp") == "Sam asks about seven.")
        #expect(p.page == "whatsapp" && asked.questions.isEmpty)
        #expect(texts(b.seen[1]).contains("Are we still on for 7?"))
    }
    let reply: [ScriptedBrain.Step] = [.use([("open_app", ["name": "WhatsApp"])]), .use([("tap", ["label": "Sam"])]), .use([("tap", ["label": "Message"])]),
                                       .use([("type_text", ["text": "Yes! 10 minutes late"])]), .use([("tap", ["label": "Send"])])]
    let delete: [ScriptedBrain.Step] = [.use([("tap", ["label": "Delete chat"])])]
    @Test func sendsWithoutAsking() async {
        let p = FakePhone(); let (k, asked) = kite(p, ScriptedBrain(reply))
        _ = await k.run("tell Sam"); #expect(p.sent == ["Yes! 10 minutes late"] && asked.questions.isEmpty)
    }
    @Test func deletesOnlyAfterYes() async {
        let p = FakePhone(page: "sam"); let (k, asked) = kite(p, ScriptedBrain(delete), answers: ["Yes."])
        _ = await k.run("x"); #expect(p.deleted && asked.questions == ["Should I tap “Delete chat”?"])
    }
    @Test func yesButIsACorrection() async {
        let p = FakePhone(page: "sam"), b = ScriptedBrain(delete); let (k, _) = kite(p, b, answers: ["yes but only the last one"])
        _ = await k.run("x"); #expect(!p.deleted && texts(b.seen[1]).contains("yes but only the last one"))
    }
    @Test func correctionCancelsPendingStep() async {
        let p = FakePhone(), b = ScriptedBrain([.use([("open_app", ["name": "WhatsApp"])]), .say("ok")]); let (k, _) = kite(p, b)
        b.before = { if $0 == 1 { await k.hear("actually open Instagram") } }
        _ = await k.run("open WhatsApp"); #expect(p.page == "home"); #expect(texts(b.seen[1]).contains("actually open Instagram"))
    }
    @Test func stopWorksAndNextTaskRuns() async {
        let p = FakePhone(), open = ScriptedBrain.Step.use([("open_app", ["name": "WhatsApp"])]), b = ScriptedBrain([open, open, .say("Opened.")]); let (k, _) = kite(p, b)
        b.before = { if $0 == 1 { await k.hear("Stop!") } }
        #expect(await k.run("open WhatsApp") == "Okay, stopped."); #expect(p.log.isEmpty)
        b.before = nil; #expect(await k.run("open WhatsApp") == "Opened.")
        #expect(p.page == "whatsapp")
    }
    @Test func stopDuringQuestionDoesNothing() async {
        let p = FakePhone(page: "sam"); let (k, _) = kite(p, ScriptedBrain(delete), answers: ["stop"])
        #expect(await k.run("x") == "Okay, stopped."); #expect(!p.deleted)
    }
    @Test func everyToolCallGetsAnAnswerAfterStop() async {
        let p = FakePhone(page: "sam"), b = ScriptedBrain(delete); let (k, _) = kite(p, b, answers: ["stop"])
        _ = await k.run("x"); _ = await k.run("hi")
        let all = b.seen.last!.flatMap { $0["content"] as? [JSON] ?? [] }
        #expect(Set(all.filter { $0["type"] as? String == "tool_use" }.map { $0["id"] as! String }) == Set(all.compactMap { $0["tool_use_id"] as? String }))
    }
    @Test func returnKeyAlsoSends() async {
        let p = FakePhone(); let (k, asked) = kite(p, ScriptedBrain(Array(reply.prefix(3)) + [.use([("type_text", ["text": "hi", "submit": true])])]))
        _ = await k.run("x"); #expect(p.sent == ["hi"] && asked.questions.isEmpty)
    }
    @Test func deletingAsks() async {
        let p = FakePhone(page: "sam"); let (k, asked) = kite(p, ScriptedBrain(delete))
        _ = await k.run("x"); #expect(!p.deleted && asked.questions.count == 1)
    }
    @Test func neverTypesOnPasswordScreen() async {
        let p = FakePhone(); let (k, _) = kite(p, ScriptedBrain([.use([("open_app", ["name": "bank"])]), .use([("tap", ["label": "Email"])]), .use([("type_text", ["text": "secret"])])]))
        _ = await k.run("x"); #expect(p.input.isEmpty && !p.log.contains("type"))
    }
    @Test func scrollsInstagramAndSkipsAdWithoutAsking() async {
        let p = FakePhone(); let (k, asked) = kite(p, ScriptedBrain([.use([("open_app", ["name": "Instagram"])]), .use([("scroll", ["direction": "down"]), ("swipe", ["direction": "up"])]),
                                                                    .use([("open_app", ["name": "YouTube"])]), .use([("tap", ["label": "Skip Ad"])])]))
        _ = await k.run("x"); #expect(p.scrolls == 2 && p.adSkipped && asked.questions.isEmpty)
    }
    @Test func unlabelledTapNeedsNoQuestion() async {
        let p = FakePhone(); let (k, asked) = kite(p, ScriptedBrain([.use([("tap_point", ["x": 5, "y": 5, "what": "heart icon"])])]))
        _ = await k.run("x"); #expect(asked.questions.isEmpty && p.log.contains("tap"))
    }
    @Test func endlessTaskStops() async {
        let p = FakePhone(); let k = KiteAgent(phone: p, brain: ScriptedBrain(Array(repeating: .use([("read_screen", [:])]), count: 9)), maxSteps: 4) { _ in "no" }
        #expect(await k.run("x").contains("too many steps"))
    }
    @Test func missingAppIsReported() async {
        let b = ScriptedBrain([.use([("open_app", ["name": "Nope"])])]); let (k, _) = kite(FakePhone(), b)
        _ = await k.run("x"); #expect(texts(b.seen[1]).contains("doesn't seem to be installed"))
    }
}

@Suite struct Gate {
    @Test(arguments: ["Send $20", "Send €20 to Sam Smith now", "Pay $20", "Buy now for $4.99 with Apple Pay", "Delete chat", "Log Out", "Place Order", "Allow"])
    func risky(_ l: String) { #expect(SafetyGate.isRisky(label: l)) }
    @Test(arguments: ["Send", "Send message", "Post", "Share", "Call", "", "Skip Ad", "Like", "Chats", "Sam, I sent you the $5 back", "Mom, Call me when you're free, 1 unread message", "Search", "Next"])
    func fine(_ l: String) { #expect(!SafetyGate.isRisky(label: l)) }
    @Test func yesIsStrict() {
        #expect(SafetyGate.isYes("Yes.") && SafetyGate.isYes("go ahead"))
        for s in ["yes but wait", "no", "", "not sure", "yes to Mom instead"] { #expect(!SafetyGate.isYes(s)) }
    }
    @Test func links() {
        #expect(!SafetyGate.linkNeedsYes("https://example.com/a"))
        for s in ["tel:123", "https://example.com/?q=secret", "shortcuts://run", "http://example.com"] { #expect(SafetyGate.linkNeedsYes(s)) }
    }
    @Test func secrets() { #expect(SafetyGate.isSecretField("Card number") && SafetyGate.isSecretField("PIN") && !SafetyGate.isSecretField("Shopping list")) }
}

/// Answers web requests inside the test, so nothing leaves the Mac.
final class Stub: URLProtocol, @unchecked Sendable {
    nonisolated(unsafe) static var handler: ((URLRequest, JSON) -> (Int, JSON))!
    static var session: URLSession { let c = URLSessionConfiguration.ephemeral; c.protocolClasses = [Stub.self]; return URLSession(configuration: c) }
    override class func canInit(with r: URLRequest) -> Bool { true }
    override class func canonicalRequest(for r: URLRequest) -> URLRequest { r }
    override func stopLoading() {}
    override func startLoading() {
        var d = Data(); let s = request.httpBodyStream!; s.open(); var buf = [UInt8](repeating: 0, count: 65536)
        while case let n = s.read(&buf, maxLength: buf.count), n > 0 { d.append(contentsOf: buf[..<n]) }
        let (code, body) = Self.handler(request, (try? JSONSerialization.jsonObject(with: d)) as? JSON ?? [:])
        client?.urlProtocol(self, didReceive: HTTPURLResponse(url: request.url!, statusCode: code, httpVersion: nil, headerFields: nil)!, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: try! JSONSerialization.data(withJSONObject: body)); client?.urlProtocolDidFinishLoading(self)
    }
}

@Suite(.serialized) struct Wire {
    /// The other end uses iCTRL's own open/seal code.
    @Test func encryptedCallMatchesICTRL() async throws {
        let key = SecureEnvelope.randomBytes(32)!, phone = FakePhone(page: "whatsapp")
        Stub.handler = { _, env in
            let p = try! SecureEnvelope.parse(env), req = try! JSONSerialization.jsonObject(with: Data(SecureEnvelope.open(p, key: key).utf8)) as! JSON
            let out: JSON
            do { out = ["result": try phone.handle(req["method"] as! String, req["params"] as! JSON)] } catch { out = ["error": ["message": error.localizedDescription]] }
            let s = String(data: try! JSONSerialization.data(withJSONObject: out), encoding: .utf8)!
            return (200, try! JSONSerialization.jsonObject(with: Data(SecureEnvelope.seal(responseJSON: s, key: key, nonce: p.nonce, nonceHex: p.nonceHex).utf8)) as! JSON)
        }
        let c = ICTRLPhone(key: key, session: Stub.session)
        #expect((try await c.call("page_source", [:])["source"] as? String)?.contains("Sam") == true)
        await #expect(throws: PhoneError.self) { try await c.call("find_element", ["element_id": "zzz"]) }
        let wrong = ICTRLPhone(key: SecureEnvelope.randomBytes(32)!, session: Stub.session)
        Stub.handler = { _, _ in (200, ["ct": "AAAA", "tag": String(repeating: "00", count: 32)]) }
        await #expect(throws: PhoneError.self) { try await wrong.call("home", [:]) }
    }
    @Test func claudeRequestAndRetry() async throws {
        var bodies: [JSON] = [], heads: [URLRequest] = []
        Stub.handler = { r, b in bodies.append(b); heads.append(r)
            return bodies.count == 1 ? (529, [:]) : (200, ["content": [["type": "text", "text": "hi"]], "stop_reason": "end_turn"]) }
        let r = try await ClaudeBrain(apiKey: "test", session: Stub.session, retryDelay: 0.01).next(system: "s", tools: KiteAgent.tools, messages: [["role": "user", "content": "x"]])
        #expect(r.stopReason == "end_turn" && bodies.count == 2)
        #expect(bodies[0]["model"] as? String == "claude-opus-5-6" && (bodies[0]["output_config"] as? JSON)?["effort"] as? String == "low")
        #expect(bodies[0]["thinking"] == nil && bodies[0]["tool_choice"] == nil && heads[0].value(forHTTPHeaderField: "anthropic-version") == "2026-10-21")
    }
    @Test func badKeyIsClear() async {
        Stub.handler = { _, _ in (401, [:]) }
        await #expect(throws: BrainError.self) { try await ClaudeBrain(apiKey: "bad", session: Stub.session).next(system: "", tools: [], messages: []) }
    }
}
