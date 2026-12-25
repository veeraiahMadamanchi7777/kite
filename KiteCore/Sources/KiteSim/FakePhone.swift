import Foundation
import KiteCore

/// A pretend iPhone with WhatsApp, Instagram and a sign-in page. Replies are shaped like iCTRL's.
public final class FakePhone: PhoneControl, @unchecked Sendable {
    struct Item { var type: String, label: String }
    public private(set) var page = "home", input = "", sent: [String] = [], deleted = false, scrolls = 0, adSkipped = false, log: [String] = []
    private let lock = NSLock()
    public init(page: String = "home") { self.page = page }

    private var items: [Item] {
        switch page {
        case "whatsapp": return [.init(type: "NavigationBar", label: "Chats"), .init(type: "Cell", label: "Sam, Are we still on for 7?, 1 unread message"),
                                 .init(type: "Cell", label: "Mom, Call me when you're free, 1 unread message"), .init(type: "Cell", label: "Priya, Thanks!")]
        case "sam": return [.init(type: "NavigationBar", label: "Sam, online"), .init(type: "StaticText", label: "Are we still on for 7?")]
            + sent.map { .init(type: "StaticText", label: "You: \($0)") }
            + [.init(type: "TextField", label: "Message"), .init(type: "Button", label: "Delete chat")] + (input.isEmpty ? [] : [.init(type: "Button", label: "Send")])
        case "instagram": return [.init(type: "StaticText", label: scrolls == 0 ? "Beach photo by Alex" : "Mountain photo \(scrolls) by Priya"), .init(type: "Button", label: "Like")]
        case "video": return [.init(type: "StaticText", label: adSkipped ? "Video playing" : "Ad playing")] + (adSkipped ? [] : [.init(type: "Button", label: "Skip Ad")])
        case "login": return [.init(type: "TextField", label: "Email"), .init(type: "SecureTextField", label: "Password")]
        default: return [.init(type: "Icon", label: "WhatsApp"), .init(type: "Icon", label: "Instagram"), .init(type: "Icon", label: "YouTube")]
        }
    }

    public func call(_ m: String, _ p: JSON) async throws -> JSON { try handle(m, p) }

    public func handle(_ m: String, _ p: JSON) throws -> JSON {
        lock.lock(); defer { lock.unlock() }
        log.append(m)
        switch m {
        case "resolve_app":
            let n = (p["text"] as? String ?? "").lowercased()
            let known = ["whatsapp": "net.whatsapp.WhatsApp", "instagram": "com.burbn.instagram", "youtube": "com.google.ios.youtube", "bank": "test.bank"]
            return ["apps": known.filter { n.contains($0.key) }.map { ["name": $0.key, "bundle_id": $0.value] as JSON }]
        case "launch_app":
            let pages = ["net.whatsapp.WhatsApp": "whatsapp", "com.burbn.instagram": "instagram", "com.google.ios.youtube": "video", "test.bank": "login"]
            guard let to = pages[p["bundle_id"] as? String ?? ""] else { throw PhoneError("not installed") }
            page = to; return ["message": "launched"]
        case "home": page = "home"; return [:]
        case "page_source":
            return ["source": items.enumerated().map { "\($1.type), label: '\($1.label)'" + ($1.type == "TextField" && !input.isEmpty ? ", value: '\(input)'" : "") + ", {{0, \(100 + $0 * 60)}, {402, 60}}" }.joined(separator: "\n"), "truncated": false]
        case "find_element":
            let want = p["element_id"] as? String ?? "", part = p["match"] as? String == "contains"
            guard let i = items.firstIndex(where: { part ? $0.label.lowercased().contains(want.lowercased()) : $0.label == want })
            else { throw PhoneError("Element not found: \(want)") }
            let e = items[i]
            return ["ref": e.label, "label": e.label, "value": "", "element_type": e.type, "visibility": "in_view", "is_text_input": e.type.hasSuffix("TextField")]
        case "tap":
            var l = p["ref"] as? String ?? ""
            if let y = p["y"] as? Double, items.indices.contains(Int((y - 100) / 60)) { l = items[Int((y - 100) / 60)].label }
            if l.hasPrefix("Sam,") { page = "sam" }
            if l == "Send" { sent.append(input); input = "" }
            if l == "Delete chat" { deleted = true }
            if l == "Skip Ad" { adSkipped = true }
            return ["message": "tapped"]
        case "type":
            let t = p["text"] as? String ?? ""
            input = (p["clear"] as? Bool ?? false) ? t : input + t
            if input.hasSuffix("\n") || p["submit"] as? Bool ?? false { sent.append(input.trimmingCharacters(in: .newlines)); input = "" }
            return ["message": "typed"]
        case "page", "swipe": scrolls += 1; return ["moved": true]
        default: return [:]
        }
    }
}

/// Plays back a fixed list of steps, so tests don't need the internet.
public final class ScriptedBrain: Brain, @unchecked Sendable {
    public enum Step { case use([(String, JSON)]), say(String), stop(String) }
    private var steps: [Step], n = 0
    public private(set) var seen: [[JSON]] = []
    public var before: ((Int) async -> Void)?
    public init(_ steps: [Step]) { self.steps = steps }
    public func next(system: String, tools: [JSON], messages: [JSON]) async throws -> BrainReply {
        seen.append(messages); await before?(seen.count)
        switch steps.isEmpty ? .say("Done.") : steps.removeFirst() {
        case .say(let t): return .init(content: [["type": "text", "text": t]], stopReason: "end_turn")
        case .stop(let r): return .init(content: [], stopReason: r)
        case .use(let c):
            return .init(content: c.map { n += 1; return ["type": "tool_use", "id": "t\(n)", "name": $0.0, "input": $0.1] }, stopReason: "tool_use")
        }
    }
}
