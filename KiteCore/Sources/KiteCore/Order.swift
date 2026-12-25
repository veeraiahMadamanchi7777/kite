import Foundation

/// What the user wants, once their sentence is understood.
public struct Order: Equatable, Sendable {
    public enum Job: String, CaseIterable, Sendable {
        case openApp, sendMessage, readMessages, call, search, tap, scrollDown, scrollUp, next, previous, goBack, goHome, chat
    }
    public var job: Job, app = "", person = "", words = ""
    public init(_ job: Job, app: String = "", person: String = "", words: String = "") {
        self.job = job; self.app = app; self.person = person; self.words = words
    }

    /// Simple commands need no model at all, so they are instant.
    static func plain(_ said: String) -> Order? {
        var w = SafetyGate.words(said)
        let start = [["hey", "kite"], ["can", "you"], ["could", "you"], ["kite"], ["hey"], ["okay"], ["ok"], ["please"], ["now"], ["just"], ["and"], ["yeah"]]
        let end = [["for", "me"], ["please"], ["now"], ["right"], ["uh"], ["um"], ["and"], ["kite"]]
        while let f = start.first(where: { w.starts(with: $0) }) { w.removeFirst(f.count) }
        while let f = end.first(where: { w.count > $0.count && w.suffix($0.count) == $0[...] }) { w.removeLast(f.count) }
        switch w.joined(separator: " ") {
        case "scroll", "scroll down", "scroll more", "scroll again", "keep scrolling", "down": return Order(.scrollDown)
        case "scroll up", "up": return Order(.scrollUp)
        case "next", "next one", "next reel", "next video", "next short", "skip", "skip this", "scroll to the next reel", "scroll to the next one", "scroll to the next video", "go to the next reel":
            return Order(.next)
        case "previous", "previous one", "previous reel", "previous video", "last reel": return Order(.previous)
        case "back", "go back": return Order(.goBack)
        case "home", "go home", "home screen", "go to the home screen": return Order(.goHome)
        case "like", "like it", "like this", "like this reel", "like the reel", "like this video", "like this post": return Order(.tap, words: "like")
        case "mute", "mute it", "mute this": return Order(.tap, words: "mute")
        default:
            guard w.first == "open", (2...4).contains(w.count), Set(w).isDisjoint(with: ["and", "the", "chat", "message", "messages", "this", "it", "that", "first", "from"]) else { return nil }
            return Order(.openApp, app: w.dropFirst().map(\.capitalized).joined(separator: " "))
        }
    }
}

extension Order {
    /// Messages go out without a question, so take the user's own words instead of the model's version of them.
    /// `person` empty: "tell her I'm late" and "reply okay thanks" go to whoever the last message was about.
    static func message(_ said: String, person: String = "", app: String = "") -> String? {
        let text = said.trimmingCharacters(in: .whitespacesAndNewlines)
        func escaped(_ s: String) -> String { NSRegularExpression.escapedPattern(for: s) }
        let who = person.isEmpty ? "(?:tell|text|message) (?:him|her|them)|reply(?: back)?(?! to\\b)(?: with| saying)?"
            : "(?:tell|text|message|whatsapp|write to|write|reply to|say to|(?:send )?(?:a )?message to) (?:my )?" + escaped(person)
        let on = app.isEmpty ? "" : "(?: on " + escaped(app) + ")?"
        guard let r = text.range(of: "(?i)\\b(?:" + who + ")" + on + "[,:]?(?: saying| that)?[,:]? +(?=\\S)", options: .regularExpression) else { return nil }
        var rest = String(text[r.upperBound...])
        if !app.isEmpty, let end = rest.range(of: "(?i),? on " + escaped(app) + "[.!]?$", options: .regularExpression) { rest.removeSubrange(end) }
        return rest.isEmpty ? nil : rest.prefix(1).uppercased() + rest.dropFirst()
    }
}

/// The parts that need a language model: understanding a sentence, and reading a screen.
public protocol Mind: Sendable {
    func understand(_ said: String) async throws -> Order
    func answer(_ question: String, screen: String) async throws -> String
    /// The number of the item to tap, or nil if none fits.
    func pick(_ request: String, from items: [String]) async throws -> Int?
}
