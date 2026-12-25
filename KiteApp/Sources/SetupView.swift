import KiteCore
import SwiftUI

struct SetupView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.scenePhase) private var phase
    @State private var problem: String?
    @State private var pairing = false

    var body: some View {
        Form {
            Section {
                if let p = model.brainProblem { Label(p, systemImage: "exclamationmark.triangle.fill").foregroundStyle(.orange) }
                else { Label("Ready", systemImage: "checkmark.circle.fill").foregroundStyle(.green) }
            } header: { Text("Thinking") } footer: {
                Text("Kite thinks with the model built into your iPhone. It's free, and what's on your screen stays on the phone.")
            }
            Section {
                if model.isPaired { Label("Helper connected", systemImage: "checkmark.circle.fill").foregroundStyle(.green) }
                Button(pairing ? "Waiting for you to tap Allow…" : model.isPaired ? "Connect again" : "Connect helper") {
                    pairing = true
                    Task {
                        do { try await model.pair(); problem = nil } catch { problem = error.localizedDescription }
                        pairing = false
                    }
                }.disabled(pairing)
                if let code = model.pairingCode {
                    Text("Allow it only if the helper shows this code: \(Text(code).font(.body.monospaced().bold()))")
                }
            } header: { Text("Helper") } footer: { Text("The helper, iCTRL, does the tapping and scrolling in other apps. After your iPhone restarts, open iCTRL and tap Start Server.") }
            Section {
                Text("In Settings, open Accessibility, then Vocal Shortcuts. Add “Start Kite” and say “Hey Kite” three times.")
                Text("To use the Action button too, open Settings, then Action Button, and choose Shortcut, then “Start Kite”.")
            } header: { Text("Hey Kite") } footer: { Text("Your iPhone listens for the phrase itself. Kite only listens once it's awake.") }
            if let problem { Section { Label(problem, systemImage: "exclamationmark.triangle.fill").foregroundStyle(.red) } }
        }
        .navigationTitle("Set up Kite")
        .onChange(of: phase, initial: true) { model.checkBrain() }
    }
}
