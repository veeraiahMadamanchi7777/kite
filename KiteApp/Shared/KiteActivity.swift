import ActivityKit
import AppIntents
import KiteCore

struct KiteActivity: ActivityAttributes {
    struct ContentState: Codable, Hashable {
        let face: Face
        init(_ face: Face) { self.face = face.withoutPrivateText }
    }
}

/// The stop button in the Dynamic Island and on the Lock Screen. It runs inside the app.
struct StopKiteIntent: LiveActivityIntent {
    static let title: LocalizedStringResource = "Stop Kite"
    @MainActor static var stop: () async -> Void = {}
    func perform() async throws -> some IntentResult { await Self.stop(); return .result() }
}
