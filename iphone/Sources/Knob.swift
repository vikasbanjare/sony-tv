import SwiftUI

// A rotary dial like a hi-fi volume knob: a ring of fine ticks over 270°, lit in the accent colour up
// to the level, round a softly lit knob with a dot that points at the level.
// Drag on it: up or right turns it up, down or left turns it down, a step every 6 points, with a
// click for each step.
//   value: the level, 0 to 1 (nil: not known yet).
//   steps: how many steps the whole range has (volume 100).
@MainActor
struct Knob: View {
    var value: Double?
    var steps: Int
    var accent: Color = Theme.accent
    var dimmed = false
    var size: CGFloat = 150
    let step: (Int) -> Void

    @Environment(\.colorScheme) private var scheme
    @State private var sent: Int?          // steps sent during this drag; nil when not dragging

    private var level: Double { min(1, max(0, value ?? 0)) }

    var body: some View {
        let dark = scheme == .dark
        let lit = dimmed ? Theme.faint(scheme) : accent
        let knobSize = size * 0.64
        ZStack {
            TickRing(level: level, lit: lit, unlit: dark ? .white.opacity(0.16) : .black.opacity(0.14))
                .animation(.easeOut(duration: 0.12), value: level)

            // The knob: lit from the top left, sitting on a soft shadow.
            Circle()
                .fill(RadialGradient(colors: dark ? [Color(hex: 0x3A3A3E), Color(hex: 0x1C1C1F), Color(hex: 0x121214)]
                                                  : [.white, Color(hex: 0xF1F1EF), Color(hex: 0xDCDCD8)],
                                     center: UnitPoint(x: 0.4, y: 0.3), startRadius: 0, endRadius: knobSize * 0.75))
                .overlay(Circle().strokeBorder(dark ? Color.white.opacity(0.10) : Color.black.opacity(0.08), lineWidth: 1))
                .overlay(Circle().strokeBorder(dark ? Color.white.opacity(0.04) : Color.black.opacity(0.04), lineWidth: 1)
                    .padding(knobSize * 0.083))
                .frame(width: knobSize, height: knobSize)
                .shadow(color: .black.opacity(dark ? 0.55 : 0.14), radius: 8, y: 5)
                .scaleEffect(sent == nil ? 1 : 0.97)
                .animation(.spring(response: 0.25, dampingFraction: 0.6), value: sent == nil)

            // The pointer: a dot near the knob's edge, turned to the level.
            Circle()
                .fill(lit)
                .frame(width: 7, height: 7)
                .offset(y: -size * 0.253)
                .rotationEffect(.degrees(-135 + 270 * level))
                .animation(.spring(response: 0.3, dampingFraction: 0.8), value: level)
        }
        .frame(width: size, height: size)
        .contentShape(Circle())
        .gesture(
            DragGesture(minimumDistance: 2)
                .onChanged { g in
                    let target = Int(((g.translation.width - g.translation.height) / 6).rounded(.towardZero))
                    let delta = target - (sent ?? 0)
                    if sent == nil { sent = 0 }
                    guard delta != 0 else { return }
                    sent = (sent ?? 0) + delta
                    tick()
                    step(delta)
                }
                .onEnded { _ in sent = nil }
        )
        .accessibilityElement()
        .accessibilityValue("\(Int((level * Double(steps)).rounded()))")
        .accessibilityAdjustableAction { direction in
            switch direction {
            case .increment: step(1)
            case .decrement: step(-1)
            @unknown default: break
            }
        }
    }
}

// 41 ticks from -135° to +135°, every 5th a little longer.
private struct TickRing: View {
    let level: Double
    let lit: Color
    let unlit: Color

    var body: some View {
        Canvas { ctx, size in
            let c = CGPoint(x: size.width / 2, y: size.height / 2)
            let outer = min(size.width, size.height) * 0.467
            let count = 41
            for i in 0..<count {
                let f = Double(i) / Double(count - 1)
                let a = (-135 + 270 * f) * .pi / 180
                let major = i % 5 == 0
                let inner = outer - (major ? 9 : 5)
                var path = Path()
                path.move(to: CGPoint(x: c.x + CGFloat(sin(a)) * outer, y: c.y - CGFloat(cos(a)) * outer))
                path.addLine(to: CGPoint(x: c.x + CGFloat(sin(a)) * inner, y: c.y - CGFloat(cos(a)) * inner))
                ctx.stroke(path, with: .color(f <= level + 0.0001 && level > 0 ? lit : unlit),
                           style: StrokeStyle(lineWidth: major ? 2 : 1.4, lineCap: .round))
            }
        }
    }
}
