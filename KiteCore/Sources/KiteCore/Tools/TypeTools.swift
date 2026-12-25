import Foundation

struct TypeTextTool: PhoneTool {
    let name = "type_text", description = "Type into the field that was tapped. replace clears it first; submit presses Return or Search."
    let properties: JSON = ["text": Kind.string, "replace": Kind.bool, "submit": Kind.bool], required = ["text"]
    func run(_ input: JSON, _ ctx: StepContext) async throws -> ToolOutcome {
        // A line break can press Return, which can send. Treat one at the end as submit, and keep the rest out.
        let raw = try input.text("text"), replace = input["replace"] as? Bool ?? false
        let submit = input["submit"] as? Bool ?? false || raw.last!.isNewline
        let text = raw.split(whereSeparator: \.isNewline).joined(separator: " ")
        _ = try await ctx.read()   // what's on screen now, not what was there a moment ago
        if ctx.screen.contains("SecureTextField") || ctx.fieldType == "SecureTextField" || SafetyGate.isSecretField(ctx.field) {
            return .refused("Not typed: this looks like a sign-in, payment or code field. The user has to fill it in.")
        }
        if ctx.field.isEmpty, ctx.keyboardHidden { return .refused("Not typed: no text field is open. Tap one first.") }
        ctx.show("Typing")
        let before = ctx.fieldTexts
        let isSearch = ctx.fieldType == "SearchField" || ctx.field.lowercased().contains("search")
        _ = try await ctx.phone.call("type", ["text": text, "clear": replace, "submit": submit && isSearch, "fast": true])
        ctx.didType(text, replacing: replace)
        if !(submit && isSearch), let wrong = try await fix(text, before: replace ? [] : before, ctx) { return .refused(wrong) }
        if submit, !isSearch {
            if let no = try await ctx.wrongText() { return .refused(no) }
            if let no = try await ctx.held() { return .refused("The text is typed but not submitted. " + no) }
            _ = try await ctx.phone.call("type", ["text": "", "submit": true])
            ctx.didType("", replacing: true)
        }
        return .acted
    }

    /// Fast typing doesn't land in every field, and slow typing can land twice, so check the field and put it right once. Returns what's wrong if that didn't help.
    private func fix(_ text: String, before: [String], _ ctx: StepContext) async throws -> String? {
        let right = Set((before + [""]).map { StepContext.plain($0 + text) })
        func isRight() async throws -> Bool {
            _ = try await ctx.read()
            return ctx.fieldTexts.contains { right.contains(StepContext.plain($0)) }
        }
        if try await isRight() || !ctx.hasField { return nil }   // some apps don't list their field at all
        let whole = (before.first ?? "") + text
        if before.count < 2, !whole.contains(where: \.isNewline) {   // a line break could send it
            try Task.checkCancellation()
            _ = try await ctx.phone.call("type", ["text": whole, "clear": true])
            if try await isRight() || ctx.fieldTexts.isEmpty { return nil }   // or don't say what it holds
        }
        return "Typed, but the field now says “\(ctx.fieldTexts.joined(separator: "” and “"))”. Use replace to put it right before going on."
    }
}
