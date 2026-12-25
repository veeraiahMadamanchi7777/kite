import KiteCore
import SwiftUI

extension Face {
    /// The one line of text shown with the face.
    var line: String {
        switch self {
        case .asleep: "Tap Kite to start"
        case .listening: "I'm listening"
        case .thinking: "Thinking"
        case .acting(let t), .asking(let t), .speaking(let t), .problem(let t): t
        }
    }
}

/// Kite, drawn from the same shapes as the app icon. The eyes show what it's doing.
struct FaceView: View {
    let face: Face
    @Environment(\.accessibilityReduceMotion) private var still

    /// Eye width, height and sideways glance, in the icon's units.
    private var eyes: (width: CGFloat, height: CGFloat, glance: CGFloat) {
        switch face {
        case .asleep: (84, 18, 0)
        case .listening: (84, 176, 0)
        case .thinking: (80, 130, 34)
        case .acting: (80, 100, -30)
        case .asking: (96, 190, 0)
        case .speaking: (80, 150, 0)
        case .problem: (84, 60, 0)
        }
    }

    var body: some View {
        ZStack {
            Tail().stroke(Color(red: 0.77, green: 0.13, blue: 0.10), style: .init(lineWidth: 58, lineCap: .round))
            Sail().fill(Color(red: 1, green: 0.35, blue: 0.26))
            Sail().fill(Color(red: 0.94, green: 0.23, blue: 0.16)).mask(Rectangle().offset(x: 310))
            ForEach([-100, 100], id: \.self) { x in
                Capsule().fill(.white).frame(width: eyes.width, height: eyes.height).offset(x: CGFloat(x) + eyes.glance, y: -70)
            }
        }
        .frame(width: 620, height: 1000)
        .rotationEffect(.degrees(face == .asleep ? 26 : 18))
        .animation(still ? nil : .spring(duration: 0.35, bounce: 0.3), value: face)
        .modifier(FitToSpace(width: 900, height: 1000))
        .accessibilityHidden(true)   // the line of text says the same
    }
}

/// Scales a drawing made at a fixed size to whatever room there is.
private struct FitToSpace: ViewModifier {
    let width: CGFloat, height: CGFloat
    func body(content: Content) -> some View {
        GeometryReader { g in
            content.scaleEffect(min(g.size.width / width, g.size.height / height))
                .frame(width: g.size.width, height: g.size.height)
        }
        .aspectRatio(width / height, contentMode: .fit)
    }
}

private struct Sail: Shape {
    func path(in r: CGRect) -> Path {
        func p(_ x: CGFloat, _ y: CGFloat) -> CGPoint { .init(x: r.midX + x, y: r.midY - 80 + y) }
        return Path { s in
            s.move(to: p(53.5, -299.6))
            s.addQuadCurve(to: p(287.2, -76.3), control: p(175.7, -193.6))
            s.addCurve(to: p(287.7, 27.3), control1: p(316.6, -45.4), control2: p(316.8, -6))
            s.addQuadCurve(to: p(23.7, 405.5), control: p(135.1, 201.9))
            s.addCurve(to: p(-23.7, 405.5), control1: p(9, 432.3), control2: p(-9, 432.3))
            s.addQuadCurve(to: p(-287.7, 27.3), control: p(-135.1, 201.9))
            s.addCurve(to: p(-287.2, -76.3), control1: p(-316.8, -6), control2: p(-316.6, -45.4))
            s.addQuadCurve(to: p(-53.5, -299.6), control: p(-175.7, -193.6))
            s.addCurve(to: p(53.5, -299.6), control1: p(-20.3, -328.4), control2: p(20.3, -328.4))
        }
    }
}

private struct Tail: Shape {
    func path(in r: CGRect) -> Path {
        func p(_ x: CGFloat, _ y: CGFloat) -> CGPoint { .init(x: r.midX + x, y: r.midY - 80 + y) }
        return Path { s in
            s.move(to: p(0, 345))
            s.addLine(to: p(0, 385))
            s.addCurve(to: p(-120, 500), control1: p(0, 490), control2: p(-50, 540))
            s.addCurve(to: p(-290, 520), control1: p(-190, 460), control2: p(-230, 450))
        }
    }
}
