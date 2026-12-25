import Foundation

struct ReadScreenTool: PhoneTool {
    let name = "read_screen", description = "Read the text and controls on the screen now.", properties: JSON = [:], required: [String] = []
    func run(_ input: JSON, _ ctx: StepContext) async throws -> ToolOutcome { .info(try await ctx.read()) }
}

struct LookTool: PhoneTool {
    let name = "look", description = "See a picture of the screen, for icons and images that have no text.", properties: JSON = [:], required: [String] = []
    func run(_ input: JSON, _ ctx: StepContext) async throws -> ToolOutcome {
        let r = try await ctx.phone.call("screenshot", ["scale": 1, "format": "jpeg"])
        guard let d = r["data"] as? String else { throw PhoneError("No picture came back.") }
        return .image(d)
    }
}
