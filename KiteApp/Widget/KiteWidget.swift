import ActivityKit
import KiteCore
import SwiftUI
import WidgetKit

@main struct KiteWidget: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: KiteActivity.self) { c in
            row(c.state.face).padding()
        } dynamicIsland: { c in
            DynamicIsland {
                DynamicIslandExpandedRegion(.center) { row(c.state.face) }
            } compactLeading: { FaceView(face: c.state.face).padding(2) }
              compactTrailing: { Image(systemName: symbol(c.state.face)).foregroundStyle(.secondary) }
              minimal: { FaceView(face: c.state.face).padding(2) }
        }
    }

    private func row(_ face: Face) -> some View {
        HStack(spacing: 12) {
            FaceView(face: face).frame(height: 48)
            Text(face.line).font(.headline).frame(maxWidth: .infinity, alignment: .leading)
            Button(intent: StopKiteIntent()) { Image(systemName: "stop.fill") }.accessibilityLabel("Stop")
        }
    }

    private func symbol(_ face: Face) -> String {
        switch face {
        case .asleep: "moon.zzz"
        case .listening: "waveform"
        case .thinking: "ellipsis"
        case .acting: "hand.tap"
        case .asking: "questionmark"
        case .speaking: "speaker.wave.2"
        case .problem: "exclamationmark"
        }
    }
}
