import Foundation

struct OpenAppTool: PhoneTool {
    let name = "open_app", description = "Open an app by name.", properties: JSON = ["name": Kind.string], required = ["name"]
    func run(_ input: JSON, _ ctx: StepContext) async throws -> ToolOutcome {
        let name = try input.text("name"); ctx.show("Opening \(name)")
        let apps = (try await ctx.phone.call("resolve_app", ["text": name]))["apps"] as? [JSON] ?? []
        // The App Store also returns apps that only look similar, so a different name is never opened.
        let same = apps.filter { Self.title($0) == SafetyGate.words(name) }
        let close = apps.filter { Self.title($0) != SafetyGate.words(name) && Set(SafetyGate.words($0["name"] as? String ?? "")).isSuperset(of: SafetyGate.words(name)) }
        if try await launch(same, ctx) { return .acted }
        if let icon = try await icon(name, ctx) {   // apps that aren't in the store, such as Settings
            _ = try await ctx.phone.call("tap", ["ref": icon])
            // The helper can't see into an app it doesn't know, so open it once more by the ID now on screen.
            _ = try await ctx.read()
            let open = ctx.screen.matches(of: #/label: '([^'\n]*)', id: 'card:([^:'\n]+):sceneID/#).first { SafetyGate.words(String($0.1)) == SafetyGate.words(name) }
            if let open { _ = try await ctx.phone.call("launch_app", ["bundle_id": String(open.2)]) }
            return .acted
        }
        if try await launch(Array(close.prefix(3)), ctx) { return .acted }
        throw PhoneError("\(name) doesn't seem to be installed.")
    }

    /// The name without its slogan: "Gmail - Email by Google" is Gmail.
    private static func title(_ app: JSON) -> [String] {
        SafetyGate.words((app["name"] as? String ?? "").split(separator: #/ [-–—|] |: /#).first.map(String.init) ?? "")
    }
    private func launch(_ apps: [JSON], _ ctx: StepContext) async throws -> Bool {
        for app in apps {
            try Task.checkCancellation()
            guard let b = app["bundle_id"] as? String else { continue }
            if (try? await ctx.phone.call("launch_app", ["bundle_id": b])) != nil { ctx.leaveField(); return true }
        }
        return false
    }
    private func icon(_ name: String, _ ctx: StepContext) async throws -> String? {
        _ = try await ctx.phone.call("home", [:]); ctx.leaveField()
        for _ in 0..<10 {   // one try per page
            try Task.checkCancellation()
            guard let e = try? await ctx.phone.call("find_element", ["element_id": name]), e["element_type"] as? String == "Icon" else { return nil }
            if e["visibility"] as? String != "offscreen" { return e["ref"] as? String }
            _ = try await ctx.phone.call("swipe", ["direction": "left"])
        }
        return nil
    }
}

struct GoHomeTool: PhoneTool {
    let name = "go_home", description = "Go to the home screen.", properties: JSON = [:], required: [String] = []
    func run(_ input: JSON, _ ctx: StepContext) async throws -> ToolOutcome {
        ctx.show("Going home")
        _ = try await ctx.phone.call("home", [:]); ctx.leaveField()
        return .acted
    }
}

struct OpenLinkTool: PhoneTool {
    let name = "open_link", description = "Open a web or app link.", properties: JSON = ["url": Kind.string], required = ["url"]
    func run(_ input: JSON, _ ctx: StepContext) async throws -> ToolOutcome {
        let url = try input.text("url")
        if SafetyGate.linkNeedsYes(url), let no = try await ctx.approve(url) { return .refused(no) }
        ctx.show("Opening a link")
        _ = try await ctx.phone.call("open_url", ["url": url]); ctx.leaveField()
        return .acted
    }
}
