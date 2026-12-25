import Foundation

struct TapTool: PhoneTool {
    let name = "tap", description = "Tap the control with this label, as shown on screen.", properties: JSON = ["label": Kind.string], required = ["label"]
    func run(_ input: JSON, _ ctx: StepContext) async throws -> ToolOutcome {
        let label = try input.text("label"); ctx.show("Tapping \(label)")
        let e = try await find(label, ctx.phone)
        // Judge the button by its real label, not by what the model called it.
        let real = [e["label"], e["value"]].compactMap { $0 as? String }.first { !$0.isEmpty } ?? ""
        let isField = e["is_text_input"] as? Bool ?? false
        if !isField {
            if SafetyGate.isRisky(label: real), let no = try await ctx.approve(real) { return .refused(no) }
            if SafetyGate.words(real).first == "send", let wrong = try await ctx.wrongText() { return .refused(wrong) }
        }
        if let no = try await ctx.held() { return .refused(no) }
        _ = try await ctx.phone.call("tap", ["ref": e["ref"]!])
        if isField { ctx.enterField(label + " " + real, type: e["element_type"] as? String ?? "") } else { ctx.leaveField() }
        return .acted
    }

    private func find(_ label: String, _ phone: PhoneControl) async throws -> JSON {
        for p: JSON in [["element_id": label], ["element_id": label, "match": "contains"]] {
            var e = (try? await phone.call("find_element", p)) ?? [:]
            if e["ref"] is String, e["visibility"] as? String == "offscreen" { e = (try? await phone.call("scroll_to_element", p)) ?? [:] }
            if e["ref"] is String { return e }
            try Task.checkCancellation()
        }
        throw PhoneError("Nothing on the screen is labelled “\(label)”.")
    }
}

struct TapPointTool: PhoneTool {
    let name = "tap_point", description = "Tap a point, in screen points, for something with no label, such as a text field. Say what it is."
    let properties: JSON = ["x": Kind.number, "y": Kind.number, "what": Kind.string], required = ["x", "y", "what"]
    func run(_ input: JSON, _ ctx: StepContext) async throws -> ToolOutcome {
        let x = try input.number("x"), y = try input.number("y"), what = try input.text("what")
        _ = try await ctx.read()   // where things are now
        if let field = ScreenItem.field(at: x, y, in: ctx.screen) {
            ctx.show("Tapping a text field")
            _ = try await ctx.phone.call("tap", ["x": x, "y": y])
            ctx.enterField(what + " " + field.label, type: field.type)
            return .acted
        }
        // Judge it by what the screen says is here, and by what the model called it.
        for label in ScreenItem.labels(at: x, y, in: ctx.screen) + [what] where SafetyGate.isRisky(label: label) {
            if let no = try await ctx.approve(label) { return .refused(no) }
            break
        }
        if let wrong = try await ctx.wrongText() { return .refused(wrong) }   // it could be a Send button with no name
        if let no = try await ctx.held() { return .refused(no) }
        ctx.show("Tapping \(what)")
        _ = try await ctx.phone.call("tap", ["x": x, "y": y]); ctx.leaveField()
        return .acted
    }
}
