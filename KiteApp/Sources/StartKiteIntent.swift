import AppIntents

/// What "Hey Kite", the Action button and Shortcuts run. Kite wakes without leaving the app you're in.
/// iOS needs both kinds: one to show the Dynamic Island from the background, one to use the microphone there.
struct StartKiteIntent: AudioRecordingIntent, LiveActivityStartingIntent {
    static let title: LocalizedStringResource = "Start Kite"
    static let description = IntentDescription("Wakes Kite so you can talk to it.")
    static let supportedModes: IntentModes = [.background, .foreground(.dynamic)]

    @MainActor func perform() async throws -> some IntentResult {
        let kite = AppModel.shared
        guard kite.isReady else { throw needsToContinueInForegroundError("Let's finish setting up Kite.") }
        await kite.wake()
        if case .problem = kite.face {   // iOS may refuse the microphone in the background, so try once more on screen
            try await continueInForeground(alwaysConfirm: false)
            await kite.wake()
        }
        return .result()
    }
}

struct KiteShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(intent: StartKiteIntent(), phrases: ["Hey \(.applicationName)", "Start \(.applicationName)"],
                    shortTitle: "Start Kite", systemImageName: "wind")
    }
}
