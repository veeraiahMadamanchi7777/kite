import Foundation

/// Runs Kite without the internet. A small model works out what the user wants, and plain code takes the steps,
/// because a small model loses its way in long tasks.
public actor LocalBrain: Brain {
    private let mind: Mind, wait: Duration
    private var order = Order(.chat), orderFor = "", calls = 0
    private var lastApp = "WhatsApp", lastPerson = ""
    private var meant: [String: String] = [:]   // "arjun" means Arjun Mama: asked once, then remembered

    /// `wait`: how long an app gets to show something before Kite looks again.
    public init(mind: Mind = AppleMind(), wait: Duration = .milliseconds(700)) { self.mind = mind; self.wait = wait }

    public func next(system: String, tools: [JSON], messages: [JSON]) async throws -> BrainReply {
        let task = Progress(messages)
        if task.id != orderFor {   // a new request, or a correction
            let last = task.said.last ?? ""
            if let o = Order.plain(last) { order = o } else if !lastPerson.isEmpty, let m = Order.message(last) { order = Order(.sendMessage, person: lastPerson, words: m) } else { order = Self.checked(try await mind.understand(task.said.joined(separator: ". ")), task.said) }
            orderFor = task.id
            if !order.person.isEmpty { lastPerson = order.person }
        }
        switch try await step(task) {
        case .use(let name, let input):
            calls += 1
            return BrainReply(content: [["type": "tool_use", "id": "kite\(calls)", "name": name, "input": input] as JSON], stopReason: "tool_use")
        case .look:
            try await Task.sleep(for: wait)
            calls += 1
            return BrainReply(content: [["type": "tool_use", "id": "kite\(calls)", "name": "read_screen", "input": [:] as JSON] as JSON], stopReason: "tool_use")
        case .say(let text): return BrainReply(content: [["type": "text", "text": text]], stopReason: "end_turn")
        }
    }

    /// A small model sometimes fills in a name nobody said.
    static func checked(_ o: Order, _ said: [String]) -> Order {
        let heard = Set(said.flatMap(SafetyGate.words)); var o = o
        func wasSaid(_ s: String) -> Bool { SafetyGate.words(s).allSatisfy { w in heard.contains(w) || heard.contains { near($0, w) } } }
        if !wasSaid(o.person) { o.person = "" }
        if !wasSaid(o.app) && !said.flatMap(SafetyGate.words).joined().contains(SafetyGate.words(o.app).joined()) { o.app = "" }
        switch o.job {
        case .openApp where o.app.isEmpty: o.job = .tap   // "turn on the subtitles"
        case .openApp where !Set(SafetyGate.words(o.app)).isDisjoint(with: ["first", "second", "third", "last", "video", "reel", "post", "chat", "profile"]):
            o = Order(.tap, words: o.app)   // "open the first video"
        case .sendMessage where SafetyGate.words(said.last ?? "").first == "share": o = Order(.tap, words: "share")
        case .sendMessage: if !o.person.isEmpty, let m = Order.message(said.last ?? "", person: o.person, app: o.app) { o.words = m }
            // "Ask Ravi if he's coming" goes to Ravi, so it's "Are you coming".
            for (from, to) in [("Is he ", "Are you "), ("Is she ", "Are you "), ("Has he ", "Have you "), ("Has she ", "Have you ")] where heard.contains("ask") && o.words.hasPrefix(from) {
                o.words = to + o.words.dropFirst(from.count)
            }
        case .readMessages where o.person.isEmpty && o.app.isEmpty:
            if !heard.contains("screen"), !heard.isDisjoint(with: ["text", "texted", "texts", "message", "messages", "messaged"]) { o.app = "WhatsApp" }
        default: break
        }
        return o
    }

    enum Next { case use(String, JSON), look, say(String) }

    private func step(_ t: Progress) async throws -> Next {
        if let bad = t.steps.last, !bad.ok { return .say(bad.trouble) }
        switch order.job {
        case .openApp: return t.did("open_app") ? .say("Done.") : .use("open_app", ["name": order.app])
        case .goHome: return t.did("go_home") ? .say("Done.") : .use("go_home", [:])
        case .next, .previous: return t.did("swipe") ? .say("") : .use("swipe", ["direction": order.job == .next ? "up" : "down"])
        case .scrollDown, .scrollUp:
            let down = order.job == .scrollDown
            if !order.app.isEmpty {
                if !t.did("open_app") { return .use("open_app", ["name": order.app]) }
                if t.steps.count == 1 { return .use("scroll", ["direction": down ? "down" : "up"]) }
            }
            // Full-screen videos don't scroll, they flick.
            if let last = t.steps.last { return last.name == "scroll" && last.text.hasPrefix("It didn't move") ? .use("swipe", ["direction": down ? "up" : "down"]) : .say("") }
            return .use("scroll", ["direction": down ? "down" : "up"])
        case .goBack:
            if t.did("tap_point") || t.did("swipe") { return .say("") }
            guard let screen = t.screen else { return .use("read_screen", [:]) }
            return Self.back(screen).map(Self.tap) ?? .use("swipe", ["direction": "right"])
        case .chat: return .say(try await answer(t, ""))
        case .tap: return try await tapNamed(t)
        case .search: return search(t)
        case .readMessages:
            if order.person.isEmpty {
                if !order.app.isEmpty, !t.did("open_app") { return .use("open_app", ["name": order.app]) }
                guard let screen = t.screen else { return .use("read_screen", [:]) }
                if !order.app.isEmpty, t.looks == 0 { return .look }   // let the app finish opening
                return .say(try await answer(t, Self.words(screen)))
            }
            if let go = try await toChat(t) { return go }
            return .say(try await answer(t, Self.words(t.screen ?? [])))
        case .call:
            if t.did("tap") { return .say("Calling.") }
            if let go = try await toChat(t) { return go }
            let video = t.said.joined().lowercased().contains("video")
            let button = (t.screen ?? []).first { i in
                let l = i.label.lowercased()
                return i.type == "Button" && l.contains("call") && l.contains("video") == video
            }
            if let button { return .use("tap", ["label": button.label]) }
            return t.looks < 3 ? .look : .say("I can't find the call button.")
        case .sendMessage: return try await send(t)
        }
    }

    /// One line, unless they asked to hear more.
    private func answer(_ t: Progress, _ screen: String) async throws -> String {
        let q = t.said.last ?? "", w = Set(SafetyGate.words(q))
        // A small model mixes up old and new messages, but the newest is simply the lowest one.
        if !order.person.isEmpty, !w.isDisjoint(with: ["recent", "latest", "last", "newest"]), let m = Self.newest(t.screen ?? []) { return "The last message says: \(m)" }
        let a = try await mind.answer(q, screen: screen)
        return Set(SafetyGate.words(q)).isDisjoint(with: ["all", "everything", "explain", "details", "whole", "full"]) ? Self.oneLine(a) : a
    }
    /// The lowest text between the top of a chat and its message box.
    static func newest(_ s: [ScreenItem]) -> String? {
        guard let box = messageBox(s) else { return nil }
        return s.filter { ["StaticText", "Cell", "Other", "TextView"].contains($0.type) && $0.y > 130 && $0.y + $0.height <= box.y + 4 && $0.label.contains(where: \.isLetter)
            && !$0.label.contains(#/^\d{1,2}:\d\d(\s?[AaPp][Mm])?$/#) }.max { ($0.y, $0.height) < ($1.y, $1.height) }?.label
    }
    static func oneLine(_ a: String) -> String {
        var first = ""
        a.enumerateSubstrings(in: a.startIndex..., options: .bySentences) { s, _, _, stop in first = s ?? ""; stop = !first.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
        let w = first.split(whereSeparator: \.isWhitespace)
        return w.prefix(25).joined(separator: " ") + (w.count > 25 ? "…" : "")
    }

    // MARK: - Jobs with several steps

    private func send(_ t: Progress) async throws -> Next {
        if t.did("tap") { return .say("Sent.") }
        if order.words.isEmpty {
            if let a = t.answer(to: Self.whatToSay) { order.words = a } else { return .use("ask_user", ["question": Self.whatToSay]) }
        }
        if !t.did("type_text", text: order.words) {
            if let go = try await toChat(t) { return go }
            guard let box = Self.messageBox(t.screen ?? []) else { return t.looks < 3 ? .look : .say("I can't find where to type.") }
            guard t.steps.last?.name == "tap_point", t.steps.last?.what == Self.box else { return Self.tap(box, as: Self.box) }
            return .use("type_text", ["text": order.words, "replace": true])
        }
        if let button = (t.screen ?? []).last(where: { $0.type == "Button" && SafetyGate.words($0.label).first == "send" }) { return .use("tap", ["label": button.label]) }
        return t.looks < 3 ? .look : .say("I typed it, but I can't find the Send button.")
    }
    private static let whatToSay = "What should I say?", who = "Who to?", box = "message box"

    /// Steps towards this person's chat. Nil once it's open.
    private func toChat(_ t: Progress) async throws -> Next? {
        if order.person.isEmpty {
            order.person = t.answer(to: Self.who) ?? lastPerson
            if order.person.isEmpty { return .use("ask_user", ["question": Self.who]) }
            lastPerson = order.person
        }
        if let a = t.steps.last(where: { $0.name == "ask_user" && $0.what.hasPrefix("Which one") || $0.what.hasPrefix("Do you mean") }) {
            let said = a.text.replacingOccurrences(of: "The user said: ", with: "")
            if a.what.hasPrefix("Do you mean") {
                guard SafetyGate.isYes(said) else { return .say("Okay, I left it.") }
                remember(String(a.what.dropFirst("Do you mean ".count).dropLast()))
            } else if !said.isEmpty, !Self.same(order.person, said) {
                // "Arjun" picks "Arjun Mama" from the names that were offered.
                let offered = a.what.dropFirst("Which one: ".count).dropLast().components(separatedBy: " or ")
                guard let one = offered.first(where: { Self.has($0, SafetyGate.words(said)) || Self.has(said, SafetyGate.words($0)) }) else { return .say("I don't see \(said).") }
                remember(one)
            }
        }
        if let m = meant[order.person.lowercased()] { order.person = m }
        if !order.app.isEmpty { lastApp = order.app }
        if !t.did("open_app") { return .use("open_app", ["name": lastApp]) }
        guard let screen = t.screen else { return .use("read_screen", [:]) }
        if Self.isChat(with: order.person, screen) { return nil }
        let taps = t.steps.filter { $0.what == Self.chatRow }.count
        if taps > 0 {
            if t.looks < 2 { return .look }
            // An app that is still opening can miss a tap.
            if taps < 3, Self.messageBox(screen) == nil, let row = Self.rows(screen).first(where: { Self.same($0.name, order.person) }) { return Self.tap(row.item, as: Self.chatRow) }
            return t.looks < 4 ? .look : .say("I couldn't open \(order.person)'s chat.")
        }

        // WhatsApp opens on the last chat, so go back to the list first.
        if Self.messageBox(screen) != nil, let b = Self.back(screen), t.steps.filter({ $0.name == "tap_point" && $0.what == b.label }).count < 3 { return Self.tap(b) }
        if Self.messageBox(screen) != nil { return t.looks < 3 ? .look : .say("I can't get to \(order.person)'s chat from here.") }
        let names = Self.rows(screen)
        let exact = names.filter { Self.same($0.name, order.person) }, part = names.filter { Self.has($0.name, SafetyGate.words(order.person)) }
        if let row = exact.first { return Self.tap(row.item, as: Self.chatRow) }
        let options = part.map(\.name).reduce(into: [String]()) { if !$0.contains($1) { $0.append($1) } }
        if options.count == 1, order.job == .readMessages { order.person = options[0]; return Self.tap(part[0].item, as: Self.chatRow) }
        if options.count == 1 { return .use("ask_user", ["question": "Do you mean \(options[0])?"]) }
        if options.count > 1 { return .use("ask_user", ["question": "Which one: \(options.prefix(3).joined(separator: " or "))?"]) }
        if !t.did("type_text") {
            if t.looks < 2 { return .look }
            if let near = names.first(where: { Self.near($0.name, order.person) }) { return .use("ask_user", ["question": "Do you mean \(near.name)?"]) }
            guard let field = Self.searchBox(screen) else { return .say("I don't see \(order.person) in \(lastApp).") }
            return t.steps.last?.what == Self.searchField ? .use("type_text", ["text": order.person, "replace": true]) : Self.tap(field, as: Self.searchField)
        }
        return t.looks < 4 ? .look : .say("I don't see \(order.person) in \(lastApp).")
    }
    private func remember(_ name: String) {
        guard name != order.person else { return }
        meant[order.person.lowercased()] = name; order.person = name; lastPerson = name
    }
    private static let chatRow = "the chat", searchField = "search field"

    private func search(_ t: Progress) -> Next {
        if t.did("type_text") { return .say("Done.") }
        if !order.app.isEmpty, !t.did("open_app") { return .use("open_app", ["name": order.app]) }
        guard let screen = t.screen else { return .use("read_screen", [:]) }
        let field = Self.searchBox(screen)
        if let last = t.steps.last, last.what == Self.searchField, field?.isField == true { return .use("type_text", ["text": order.words, "replace": true, "submit": true]) }
        if let field, t.steps.filter({ $0.what == Self.searchField }).count < 3 { return Self.tap(field, as: Self.searchField) }
        return t.looks < 3 ? .look : .say("I can't find the search box.")
    }

    private func tapNamed(_ t: Progress) async throws -> Next {
        if t.did("tap_point") { return .say("Done.") }
        guard let screen = t.screen else { return .use("read_screen", [:]) }
        let items = screen.filter { !$0.label.isEmpty && $0.type != "Application" && $0.type != "Window" }.prefix(80)
        let want = SafetyGate.words(order.words)
        if !want.isEmpty, let i = items.first(where: { SafetyGate.words($0.label) == want }) { return Self.tap(i) }
        if let n = try await mind.pick(t.said.last ?? "", from: items.map { "\($0.type) \"\($0.label.prefix(80))\"" }) { return Self.tap(items[n]) }
        return .say("I can't see that here.")
    }

    // MARK: - Reading the screen

    static func tap(_ i: ScreenItem) -> Next { tap(i, as: i.label) }
    static func tap(_ i: ScreenItem, as what: String) -> Next { .use("tap_point", ["x": i.x + i.width / 2, "y": i.y + i.height / 2, "what": what]) }

    static func back(_ s: [ScreenItem]) -> ScreenItem? {
        s.first { $0.type == "Button" && $0.y < 160 && $0.x < 120 && ["back", "chats", "close", "cancel"].contains(SafetyGate.words($0.label).first ?? "") }
    }
    static func messageBox(_ s: [ScreenItem]) -> ScreenItem? {
        s.last { ($0.type == "TextField" || $0.type == "TextView") && !SafetyGate.words($0.label + " " + $0.value).starts(with: ["search"]) }
    }
    static func searchBox(_ s: [ScreenItem]) -> ScreenItem? {
        s.first { $0.type == "SearchField" } ?? s.first { $0.isField && $0.label.lowercased().contains("search") }
            ?? s.first { SafetyGate.words($0.label).first == "search" && !$0.isContainer }
    }
    /// A chat has a box to type in, and the person's name at the top.
    static func isChat(with person: String, _ s: [ScreenItem]) -> Bool {
        messageBox(s) != nil && s.contains { $0.y < 130 && $0.type != "Application" && (same(name($0.label), person) || same($0.label, person)) }
    }
    /// The rows of a chat list. A row starts with the name: "Amma, See you soon, 9:14 AM".
    static func rows(_ s: [ScreenItem]) -> [(name: String, item: ScreenItem)] {
        s.filter { !$0.label.isEmpty && $0.y > 60 && !$0.isField && !["Application", "Window", "NavigationBar", "Toolbar", "TabBar", "Icon", "Key"].contains($0.type) }
            .map { (name($0.label), $0) }
    }
    static func name(_ label: String) -> String { String(label.split(separator: ",").first ?? "").trimmingCharacters(in: .whitespaces) }
    static func same(_ a: String, _ b: String) -> Bool { !SafetyGate.words(a).isEmpty && SafetyGate.words(a) == SafetyGate.words(b) }
    static func has(_ name: String, _ w: [String]) -> Bool {
        let n = SafetyGate.words(name)
        return !w.isEmpty && n.count <= 6 && Set(n).isSuperset(of: w)
    }
    /// One letter apart: speech recognition writes "Ama" for "Amma".
    static func near(_ a: String, _ b: String) -> Bool {
        let x = Array(SafetyGate.words(a).joined(separator: " ")), y = Array(SafetyGate.words(b).joined(separator: " "))
        guard min(x.count, y.count) >= 3, abs(x.count - y.count) <= 1, x != y else { return false }
        let head = zip(x, y).prefix { $0 == $1 }.count, tail = zip(x.reversed(), y.reversed()).prefix { $0 == $1 }.count
        return head + tail >= max(x.count, y.count) - 1
    }
    /// What the screen says, for the model to read. The end matters most: that's where new messages are.
    static func words(_ s: [ScreenItem]) -> String {
        var lines: [String] = []
        for i in s.sorted(by: { ($0.y, $0.x) < ($1.y, $1.x) }) where !["Application", "Window", "Key"].contains(i.type) {
            let l = i.value.isEmpty || i.value == i.label ? i.label : i.label + ": " + i.value
            if !l.isEmpty, !lines.suffix(4).contains(where: { $0.contains(l) }) { lines.append(l) }
        }
        return String(lines.joined(separator: "\n").suffix(6000))
    }
}

/// The current task, read from the conversation so far.
struct Progress {
    struct Step { let name: String, what: String, ok: Bool, text: String, typed: String
        /// What went wrong, without the wording meant for the model.
        var trouble: String {
            var t = text
            for p in ["Failed: ", "Not done: ", "Not typed: ", "Not sent: "] where t.hasPrefix(p) { t.removeFirst(p.count) }
            return t.hasPrefix("Not done.") ? "Okay, I left it." : t
        }
    }
    private(set) var said: [String] = [], steps: [Step] = [], screen: [ScreenItem]?, id = ""
    private static let later = "The user just said: "

    init(_ messages: [JSON]) {
        func blocks(_ m: JSON) -> [JSON] { m["content"] as? [JSON] ?? [] }
        func text(_ b: JSON) -> String? { b["type"] as? String == "text" ? b["text"] as? String : nil }
        let start = messages.lastIndex { m in m["role"] as? String == "user" && blocks(m).allSatisfy { text($0).map { !$0.hasPrefix(Self.later) } ?? false } } ?? 0
        var open: [String: JSON] = [:]
        for m in messages[start...] {
            for b in blocks(m) {
                if m["role"] as? String == "assistant" { if let i = b["id"] as? String { open[i] = b }; continue }
                if let t = text(b) {
                    said.append(t.hasPrefix(Self.later) ? String(t.dropFirst(Self.later.count)) : t)
                    steps = []; continue   // start again with what they said
                }
                guard let call = open[b["tool_use_id"] as? String ?? ""] else { continue }
                let input = call["input"] as? JSON ?? [:], result = b["content"] as? String ?? ""
                steps.append(Step(name: call["name"] as? String ?? "", what: input["what"] as? String ?? input["question"] as? String ?? "",
                                  ok: !(b["is_error"] as? Bool ?? false), text: result, typed: input["text"] as? String ?? ""))
                if result.contains("<screen>") { screen = ScreenItem.all(in: result) }
            }
        }
        id = "\(start).\(said.count)"
    }

    func did(_ name: String) -> Bool { steps.contains { $0.name == name } }
    func did(_ name: String, text: String) -> Bool { steps.contains { $0.name == name && $0.typed == text } }
    /// How many times in a row Kite has only looked.
    var looks: Int { steps.reversed().prefix { $0.name == "read_screen" }.count }
    func answer(to question: String) -> String? {
        steps.last { $0.what == question }.map { $0.text.replacingOccurrences(of: "The user said: ", with: "") }.flatMap { $0.isEmpty ? nil : $0 }
    }
}
