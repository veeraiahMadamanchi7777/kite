import Foundation

/// One thing Kite can do on the phone.
public protocol PhoneTool {
    var name: String { get }
    var description: String { get }
    var properties: JSON { get }
    var required: [String] { get }
    func run(_ input: JSON, _ ctx: StepContext) async throws -> ToolOutcome
}

public enum ToolOutcome {
    case acted              // did something, so the agent reads the new screen
    case info(String)
    case image(String)      // base64 JPEG
    case refused(String)    // not done, and why
}

/// Every action Kite knows, in the order the model sees them.
public enum PhoneTools {
    public static let all: [any PhoneTool] = [
        OpenAppTool(), ReadScreenTool(), LookTool(), TapTool(), TapPointTool(), TypeTextTool(),
        ScrollTool(), SwipeTool(), GoHomeTool(), OpenLinkTool(), AskUserTool(),
    ]
}

extension PhoneTool {
    var schema: JSON {
        ["name": name, "description": description,
         "input_schema": ["type": "object", "properties": properties, "required": required, "additionalProperties": false] as JSON]
    }
}

/// What the tools share while Kite works: the phone, what's on screen, what was typed, and the only way to get approval.
public final class StepContext {
    public let phone: PhoneControl
    public private(set) var screen = "", keyboardHidden = false
    public private(set) var typed = ""          // what Kite put in the current field
    public private(set) var field = "", fieldType = ""
    private let ask: KiteAgent.Ask, onState: (KiteState) -> Void
    var corrected: () async -> Bool = { false }   // has the user said something Claude hasn't seen yet?

    init(phone: PhoneControl, onState: @escaping (KiteState) -> Void, ask: @escaping KiteAgent.Ask) {
        self.phone = phone; self.onState = onState; self.ask = ask
    }

    public func show(_ step: String) { onState(.acting(step)) }
    public func enterField(_ label: String, type: String) { field = label; fieldType = type; typed = "" }
    public func leaveField() { enterField("", type: "") }
    public func didType(_ text: String, replacing: Bool) { typed = replacing ? text : typed + text }
    func startOver() { screen = ""; leaveField() }

    public func question(_ q: String) async -> String { onState(.asking(q)); return await ask(q) }

    /// Asks the user before something that matters. Returns nil for a plain yes, otherwise what to tell the model.
    public func approve(_ label: String) async throws -> String? {
        let q = "Should I tap “\(label)”?"
        if let no = try await held() { return no }
        let said = await question(q)
        try Task.checkCancellation()
        if SafetyGate.isStop(said) { throw CancellationError() }
        guard SafetyGate.isYes(said) else { return "Not done. Kite asked “\(q)” and the user said: “\(said)”" }
        return try await held()
    }

    /// The last look before doing something: "stop" ends the task, and new words from the user hold it back.
    func held() async throws -> String? {
        try Task.checkCancellation()
        return await corrected() ? "Not done: the user spoke. See their words below." : nil
    }

    /// Nobody checks a message before it goes, so what's in the box must be exactly what Kite typed, with no old draft or typing slip.
    func wrongText() async throws -> String? {
        guard !typed.isEmpty else { return nil }
        _ = try await read()
        let there = fieldTexts
        if there.isEmpty || there.contains(where: { Self.plain($0) == Self.plain(typed) }) { return nil }   // some apps don't say what a field holds
        return "Not sent: the box says “\(there.joined(separator: "” and “"))”. Type the whole message again with replace, then send it."
    }

    /// iPhone curls quotes as they're typed.
    static func plain(_ s: String) -> String { s.replacing("’", with: "'").replacing("“", with: "\"").replacing("”", with: "\"").trimmingCharacters(in: .whitespacesAndNewlines) }

    /// What the filled-in text fields on screen hold.
    var fieldTexts: [String] {
        screen.matches(of: #/(?m)^\s*(?:TextField|TextView|SearchField)\b[^\n]*?, value: '((?s:.*?))'(?=, id: '|, \{\{)/#).map { String($0.1) }.filter { !$0.isEmpty }
    }

    var hasField: Bool { screen.contains(#/(?m)^\s*(?:TextField|TextView|SearchField)\b/#) }

    public func read() async throws -> String {
        let r = try await phone.call("page_source", ["visible_only": true, "max_children": 50])
        screen = r["source"] as? String ?? ""
        keyboardHidden = (r["keyboard"] as? JSON)?["visible"] as? Bool == false
        var out = screen
        if let items = r["ocr_items"] as? [JSON] {
            out += "\nText read from the picture:\n" + items.compactMap { i in
                (i["label"] as? String).map { "\($0) at \(i["center_x"] ?? "?"),\(i["center_y"] ?? "?")" } }.joined(separator: "\n")
        }
        if r["truncated"] as? Bool == true { out += "\n(More is on this screen than is listed.)" }
        return "<screen>\n\(out)\n</screen>"
    }
}

/// Reading what the model sent, and describing what it may send.
extension Dictionary where Key == String, Value == Any {
    func text(_ k: String) throws -> String {
        guard let v = self[k] as? String, !v.isEmpty else { throw PhoneError("Missing \(k).") }
        return v
    }
    func number(_ k: String) throws -> Double {
        guard let v = (self[k] as? NSNumber)?.doubleValue, v.isFinite else { throw PhoneError("Missing \(k).") }
        return v
    }
}
enum Kind {
    static let string: JSON = ["type": "string"], number: JSON = ["type": "number"], bool: JSON = ["type": "boolean"]
    static func oneOf(_ v: [String]) -> JSON { ["type": "string", "enum": v] }
}
