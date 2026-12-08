import SwiftUI

// A dial drawn as a tape: one thin line of ticks wrapped round a drum, so the ticks bunch up, shrink
// and fade as they turn away at the edges (a 2.5D look), with a glass circle fixed in the middle that
// reads the value. Drag the tape and it follows your finger, one step per tick, with a click for
// each; flick it and it carries on a little.
//   value:     where the tape is, in steps (nil: not known yet).
//   range:     the lowest and highest step. With "wraps" (a colour wheel) the tape never ends and
//              the range is one turn.
//   tickColor: paints every tick its own colour (the colour wheel). Without it, the ticks up to the
//              value are the accent colour and the rest are faint.
//   step:      called with +n / -n as ticks pass the middle.
@MainActor
struct TapeDial: View {
    var value: Double?
    var range: ClosedRange<Int> = 0...100
    var wraps = false
    var major = 10
    var spacing: CGFloat = 10
    var accent: Color = Theme.lime
    var tickColor: ((Int) -> Color)? = nil
    var label: (Int) -> String = { String($0) }
    var readout: String
    var unit: String? = nil
    var knob: Color? = nil
    var dimmed = false
    let step: (Int) -> Void

    @Environment(\.colorScheme) private var scheme
    @State private var start: Double?      // where the tape was when the finger went down
    @State private var drag: CGFloat = 0
    @State private var sent = 0            // whole steps already sent during this drag
    @State private var settle: Double?     // after letting go, rest here until "value" catches up
    @State private var settleID = 0
    @State private var ignoring = false    // this drag is a scroll, not a turn of the tape

    private var position: Double {
        if let start { return clamp(start - Double(drag / spacing)) }
        return settle ?? value ?? Double(range.lowerBound)
    }

    private func clamp(_ v: Double) -> Double {
        wraps ? v : min(Double(range.upperBound), max(Double(range.lowerBound), v))
    }

    var body: some View {
        ZStack {
            TapeTicks(position: position, range: range, wraps: wraps, major: major, spacing: spacing,
                      accent: accent, tickColor: tickColor, label: label, ink: Theme.ink(scheme), dimmed: dimmed)
                .animation(start == nil ? .spring(response: 0.45, dampingFraction: 0.85) : nil, value: position)
            knobView
        }
        .frame(height: 96)
        .contentShape(Rectangle())
        // Simultaneous, so a scroll view around the dial still scrolls; a drag that starts mostly up
        // or down is left to it.
        .simultaneousGesture(
            DragGesture(minimumDistance: 4)
                .onChanged { g in
                    if ignoring { return }
                    if start == nil && abs(g.translation.height) > abs(g.translation.width) {
                        ignoring = true
                        return
                    }
                    if start == nil {
                        start = position.rounded()
                        sent = 0
                        settle = nil
                    }
                    drag = g.translation.width
                    move(to: Int(clamp((start ?? 0) - Double(drag / spacing)).rounded()))
                }
                .onEnded { g in
                    if ignoring {
                        ignoring = false
                        return
                    }
                    guard start != nil else { return }
                    // A flick carries on a little, at most 12 ticks.
                    let fling = (g.predictedEndTranslation.width - g.translation.width) * 0.3 / spacing
                    let extra = max(-12, min(12, Int(fling.rounded())))
                    let base = start ?? 0
                    move(to: Int(clamp(base - Double(drag / spacing) - Double(extra)).rounded()))
                    settle = base + Double(sent)
                    start = nil
                    drag = 0
                    settleID += 1
                    let id = settleID
                    Task { @MainActor in
                        try? await Task.sleep(nanoseconds: 1_500_000_000)
                        if settleID == id { settle = nil }
                    }
                }
        )
        .onChange(of: value) { _, now in
            if let now, let settle, abs(now - settle) < 0.5 { self.settle = nil }
        }
        .accessibilityElement()
        .accessibilityLabel(readout + (unit.map { " " + $0 } ?? ""))
        .accessibilityAdjustableAction { direction in
            switch direction {
            case .increment: step(1)
            case .decrement: step(-1)
            @unknown default: break
            }
        }
    }

    // Sends the steps between where the tape has been sent to and where it is now.
    private func move(to target: Int) {
        let base = Int((start ?? 0).rounded())
        let delta = (target - base) - sent
        guard delta != 0 else { return }
        sent += delta
        tick()
        step(delta)
    }

    // The fixed circle in the middle: frosted glass, a thin accent ring, and the value.
    private var knobView: some View {
        let dragging = start != nil
        return ZStack {
            Circle()
                .fill((knob ?? accent).opacity(dimmed ? 0.1 : 0.4))
                .frame(width: 84, height: 84)
                .blur(radius: 22)
            VStack(spacing: -2) {
                Text(readout)
                    .font(.system(size: 22, weight: .medium, design: .rounded).monospacedDigit())
                    .contentTransition(.numericText())
                if let unit {
                    Text(unit)
                        .font(.system(size: 9, weight: .medium))
                        .textCase(.uppercase)
                        .opacity(0.6)
                }
            }
            .foregroundStyle(knob == nil ? Theme.ink(scheme) : Color.white)
            .shadow(color: knob == nil ? .clear : .black.opacity(0.3), radius: 2)
            .frame(width: 64, height: 64)
            .liquidGlass(in: Circle(), clear: false, tint: knob?.opacity(0.85))
            .overlay(Circle().stroke((knob ?? accent).opacity(dimmed ? 0.25 : 0.9), lineWidth: 1.5).padding(-3))
        }
        .scaleEffect(dragging ? 1.08 : 1)
        .animation(.spring(response: 0.3, dampingFraction: 0.6), value: dragging)
        .animation(.easeOut(duration: 0.15), value: readout)
        .allowsHitTesting(false)
    }
}

// The ticks, drawn on a drum: a tick "arc" steps from the middle sits at radius·sin(angle), its depth
// cos(angle) shrinks, thins and fades it, and the far edges lift a little as if seen from just above.
private struct TapeTicks: View, Animatable {
    var position: Double
    let range: ClosedRange<Int>
    let wraps: Bool
    let major: Int
    let spacing: CGFloat
    let accent: Color
    let tickColor: ((Int) -> Color)?
    let label: (Int) -> String
    let ink: Color
    let dimmed: Bool

    var animatableData: Double {
        get { position }
        set { position = newValue }
    }

    var body: some View {
        Canvas { ctx, size in
            let mid = size.width / 2
            let radius = Double(size.width / 2)
            let line = size.height * 0.58
            let lift: CGFloat = 10
            func point(_ angle: Double) -> CGPoint {
                CGPoint(x: mid + CGFloat(radius * sin(angle)), y: line - lift * CGFloat(1 - cos(angle)))
            }

            // The single line the ticks stand on, fading out at both ends.
            var path = Path()
            for k in 0...40 {
                let a = -Double.pi / 2 + Double.pi * Double(k) / 40
                if k == 0 { path.move(to: point(a)) } else { path.addLine(to: point(a)) }
            }
            ctx.stroke(path, with: .linearGradient(
                Gradient(colors: [ink.opacity(0), ink.opacity(dimmed ? 0.1 : 0.22), ink.opacity(0)]),
                startPoint: CGPoint(x: 0, y: line), endPoint: CGPoint(x: size.width, y: line)), lineWidth: 1)

            let reach = radius * .pi / 2 / Double(spacing)
            let low = Int((position - reach).rounded(.down))
            let high = Int((position + reach).rounded(.up))
            guard low <= high else { return }
            let turn = range.count
            for i in low...high {
                if !wraps && !range.contains(i) { continue }
                let angle = (Double(i) - position) * Double(spacing) / radius
                guard abs(angle) < .pi / 2 else { continue }
                let depth = cos(angle)
                let n = wraps ? ((i - range.lowerBound) % turn + turn) % turn + range.lowerBound : i
                let isMajor = n % major == 0
                let at = point(angle)
                let height = (isMajor ? 30 : 16) * CGFloat(0.55 + 0.45 * depth)
                let width = (isMajor ? 2.2 : 1.4) * CGFloat(0.5 + 0.5 * depth)
                var alpha = pow(depth, 1.5) * (dimmed ? 0.4 : 1)

                let colour: Color
                if let tickColor {
                    colour = tickColor(n)
                } else if Double(i) <= position + 0.001 {
                    colour = accent
                } else {
                    colour = ink
                    alpha *= isMajor ? 0.4 : 0.25
                }
                let rect = CGRect(x: at.x - width / 2, y: at.y - height, width: width, height: height)
                ctx.fill(Path(roundedRect: rect, cornerRadius: width / 2), with: .color(colour.opacity(alpha)))

                // Numbers under the big ticks, except under the circle.
                if isMajor && abs(at.x - mid) > 40 {
                    let text = Text(label(n))
                        .font(.system(size: 10 * CGFloat(0.7 + 0.3 * depth), weight: .medium).monospacedDigit())
                        .foregroundStyle(ink.opacity(0.5 * alpha))
                    ctx.draw(text, at: CGPoint(x: at.x, y: at.y + 13))
                }
            }
        }
    }
}
