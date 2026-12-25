import Foundation

struct ScrollTool: PhoneTool {
    let name = "scroll", description = "Scroll a list or page."
    let properties: JSON = ["direction": Kind.oneOf(["up", "down"]), "screens": Kind.number], required = ["direction"]
    func run(_ input: JSON, _ ctx: StepContext) async throws -> ToolOutcome {
        ctx.show("Scrolling")
        let screens = min(max((input["screens"] as? NSNumber)?.doubleValue ?? 1, 0.5), 3)
        let r = try await ctx.phone.call("page", ["direction": try input.text("direction"), "distance": screens])
        if r["moved"] as? Bool == false { return .info("It didn't move: this is the end.\n" + (try await ctx.read())) }
        return .acted
    }
}

struct SwipeTool: PhoneTool {
    let name = "swipe", description = "Flick the screen, for example up for the next video."
    let properties: JSON = ["direction": Kind.oneOf(["up", "down", "left", "right"])], required = ["direction"]
    func run(_ input: JSON, _ ctx: StepContext) async throws -> ToolOutcome {
        ctx.show("Swiping")
        _ = try await ctx.phone.call("swipe", ["direction": try input.text("direction")])
        return .acted
    }
}
