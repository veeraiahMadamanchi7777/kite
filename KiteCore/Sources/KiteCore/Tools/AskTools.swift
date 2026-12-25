import Foundation

struct AskUserTool: PhoneTool {
    let name = "ask_user", description = "Ask the user something you cannot go on without, such as which of two people they mean. Never for permission.", properties: JSON = ["question": Kind.string], required = ["question"]
    func run(_ input: JSON, _ ctx: StepContext) async throws -> ToolOutcome {
        .info("The user said: \(await ctx.question(try input.text("question")))")
    }
}
