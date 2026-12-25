// Talk to Kite in the terminal, with a pretend phone. Needs ANTHROPIC_API_KEY.
import Foundation
import KiteCore
import KiteSim

guard let key = ProcessInfo.processInfo.environment["ANTHROPIC_API_KEY"], !key.isEmpty else {
    print("Set ANTHROPIC_API_KEY first. Each request is billed to that key."); exit(1)
}
let agent = KiteAgent(phone: FakePhone(), brain: ClaudeBrain(apiKey: key), onState: { if case .acting(let s) = $0 { print("  · \(s)") } }) { q in
    print("Kite: \(q)"); return readLine() ?? "no"
}
print("Kite is listening (pretend phone). Ctrl-D to quit.")
while let line = readLine() { if !line.isEmpty { print("Kite:", await agent.run(line)) } }
