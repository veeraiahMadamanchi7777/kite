import KiteCore
import SwiftUI

struct HomeView: View {
    @Environment(AppModel.self) private var model
    @State private var settings = false

    var body: some View {
        if model.isReady { home } else { NavigationStack { SetupView() } }
    }

    private var home: some View {
        VStack(spacing: 24) {
            HStack {
                Spacer()
                Button { settings = true } label: { Image(systemName: "gearshape").font(.title3) }.accessibilityLabel("Settings")
                    .disabled(model.isAwake)   // new keys start a new conversation, so the old one must be over
            }
            Spacer()
            Button { Task { await model.wake() } } label: { FaceView(face: model.face).frame(maxHeight: 320) }
                .buttonStyle(.plain).accessibilityLabel("Start Kite")
                .allowsHitTesting(!model.isAwake).accessibilityHidden(model.isAwake)   // disabling it would fade the face
            ScrollView { Text(model.face.line).font(.title2.weight(.semibold)).multilineTextAlignment(.center).frame(maxWidth: .infinity) }
                .scrollBounceBehavior(.basedOnSize).frame(maxHeight: 200)
                .accessibilityIdentifier("line").accessibilityAddTraits(.updatesFrequently)
            Button("Stop", systemImage: "stop.fill") { Task { await model.sleep() } }
                .buttonStyle(.glassProminent).controlSize(.extraLarge).tint(.red)
                .opacity(model.isAwake ? 1 : 0).disabled(!model.isAwake).accessibilityHidden(!model.isAwake)
        }
        .padding()
        .background { Sky().ignoresSafeArea() }
        .sheet(isPresented: $settings) { NavigationStack { SetupView() } }
    }
}

/// The icon's sky.
struct Sky: View {
    @Environment(\.colorScheme) private var scheme
    var body: some View {
        LinearGradient(colors: scheme == .dark
            ? [Color(red: 0.11, green: 0.20, blue: 0.31), Color(red: 0.03, green: 0.07, blue: 0.12)]
            : [Color(red: 0.87, green: 0.95, blue: 1), Color(red: 0.53, green: 0.80, blue: 1)], startPoint: .top, endPoint: .bottom)
    }
}
