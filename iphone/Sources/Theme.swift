import SwiftUI

// The look: pale dotted pages, soft grey cards with a white inner glow, feathered colour tiles, Apple
// glass for what floats, and green for what's on. Thin type.
enum Theme {
    static let lime = Color(hex: 0xE4F24A)
    static let neon = lime
    static let radius: CGFloat = 34

    static func page(_ s: ColorScheme) -> Color { s == .dark ? .black : Color(hex: 0xE5E5E5) }
    static func surface(_ s: ColorScheme) -> Color { s == .dark ? Color(hex: 0x121212) : Color(hex: 0xF3F3F3) }
    static func raised(_ s: ColorScheme) -> Color { s == .dark ? Color(hex: 0x1C1C1C) : Color(hex: 0xFAFAFA) }
    static func hairline(_ s: ColorScheme) -> Color { s == .dark ? .white.opacity(0.08) : .black.opacity(0.05) }
    static func ink(_ s: ColorScheme) -> Color { s == .dark ? Color(hex: 0xF2F2F2) : Color(hex: 0x1D1D1F) }
    static func soft(_ s: ColorScheme) -> Color { s == .dark ? Color(hex: 0x8C8C8C) : Color(hex: 0x9A9A9A) }
    static func faint(_ s: ColorScheme) -> Color { s == .dark ? .white.opacity(0.18) : .black.opacity(0.14) }
    // The thin rainbow edge on glass, like light caught in its rim.
    static let rim = AngularGradient(colors: [Color(hex: 0xFFB3D1), Color(hex: 0xFFE59A), Color(hex: 0xA8F0B8),
                                              Color(hex: 0x9AD8FF), Color(hex: 0xD2B3FF), Color(hex: 0xFFB3D1)],
                                     center: .center)
}

// A card of Apple glass (iOS 26); on older iOS a pale card, charcoal in dark mode.
struct Card: ViewModifier {
    var radius: CGFloat
    var fill: Color?
    @Environment(\.colorScheme) private var scheme

    @ViewBuilder
    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        if #available(iOS 26.0, *) {
            content.glassEffect(fill.map { Glass.regular.tint($0) } ?? Glass.regular, in: shape)
        } else {
            content
                .background(shape.fill(fill ?? Theme.surface(scheme))
                    .shadow(color: .black.opacity(scheme == .dark ? 0 : 0.06), radius: 16, y: 8))
                .overlay(shape.strokeBorder(scheme == .dark ? Color.white.opacity(0.07) : Color.white.opacity(0.9),
                                            lineWidth: scheme == .dark ? 0.5 : 1))
        }
    }
}

// Interactive Apple glass for what floats (OK, the playback bar, Sync's controls): it lifts and
// glows under your finger. Older iOS: frosted material with a rainbow rim.
struct Frost: ViewModifier {
    var radius: CGFloat
    @Environment(\.colorScheme) private var scheme

    @ViewBuilder
    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        if #available(iOS 26.0, *) {
            content.glassEffect(.regular.interactive(), in: shape)
        } else {
            older(content, shape)
        }
    }

    private func older(_ content: Content, _ shape: RoundedRectangle) -> some View {
        content
            .background(.ultraThinMaterial, in: shape)
            .background(shape.fill(scheme == .dark ? Color.white.opacity(0.04) : Color.white.opacity(0.45)))
            .overlay(shape.strokeBorder(Theme.rim, lineWidth: 1).opacity(scheme == .dark ? 0.45 : 0.7))
            .overlay(shape.strokeBorder(LinearGradient(colors: [.white.opacity(0.6), .clear], startPoint: .top, endPoint: .center),
                                        lineWidth: 0.8))
            .shadow(color: .black.opacity(scheme == .dark ? 0.4 : 0.08), radius: 14, y: 8)
    }
}

extension View {
    func card(_ radius: CGFloat = Theme.radius, fill: Color? = nil) -> some View { modifier(Card(radius: radius, fill: fill)) }
    func glass(_ radius: CGFloat) -> some View { modifier(Frost(radius: radius)) }
}

// A fine tick ruler: the level is the one tall tick. Drag sideways to change it, a step every 8 points.
@MainActor
struct Ruler: View {
    var value: Double?          // 0-1
    var steps: Int
    var color: Color = .white
    let step: (Int) -> Void
    @State private var sent: Int?

    var body: some View {
        let level = min(1, max(0, value ?? 0))
        Canvas { context, size in
            let count = 31
            let on = Int((level * Double(count - 1)).rounded())
            for i in 0..<count {
                let x = 4 + (size.width - 8) * CGFloat(i) / CGFloat(count - 1)
                let edge = 1 - abs(Double(i) / Double(count - 1) - 0.5) * 1.2
                let tall = i == on
                let h: CGFloat = tall ? size.height : size.height * 0.42
                var path = Path()
                path.move(to: CGPoint(x: x, y: size.height))
                path.addLine(to: CGPoint(x: x, y: size.height - h))
                context.stroke(path, with: .color(color.opacity(tall ? 1 : 0.55 * edge)),
                               style: StrokeStyle(lineWidth: tall ? 2.5 : 1.3, lineCap: .round))
            }
        }
        .frame(height: 30)
        .contentShape(Rectangle())
        .gesture(
            DragGesture(minimumDistance: 2)
                .onChanged { g in
                    let target = Int((g.translation.width / 8).rounded(.towardZero))
                    let delta = target - (sent ?? 0)
                    if sent == nil { sent = 0 }
                    guard delta != 0 else { return }
                    sent = (sent ?? 0) + delta
                    tick()
                    step(delta)
                }
                .onEnded { _ in sent = nil }
        )
        .animation(.easeOut(duration: 0.12), value: level)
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

// A small grey label.
struct Caption: View {
    let text: String
    @Environment(\.colorScheme) private var scheme
    init(_ text: String) { self.text = text }
    var body: some View {
        Text(text).font(.system(size: 13)).foregroundStyle(Theme.soft(scheme))
    }
}

// A small green tag ("On"), grey when off.
struct Tag: View {
    let text: String
    var lit = true
    @Environment(\.colorScheme) private var scheme
    var body: some View {
        Text(text)
            .font(.system(size: 11, weight: .medium))
            .foregroundStyle(lit ? Color.white : Theme.soft(scheme))
            .padding(.horizontal, 8)
            .padding(.vertical, 3)
            .background(Capsule().fill(lit ? Theme.green : Theme.raised(scheme)))
    }
}

// A pill button; selected ones are filled in ink.
struct Chip: View {
    let title: String
    var swatch: Color? = nil
    var selected = false
    let action: () -> Void
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        Button {
            haptic()
            action()
        } label: {
            HStack(spacing: 6) {
                if let swatch { Circle().fill(swatch).frame(width: 12, height: 12).overlay(Circle().strokeBorder(Theme.hairline(scheme))) }
                Text(title).font(.system(size: 13))
            }
            .foregroundStyle(selected ? Theme.page(scheme) : Theme.ink(scheme))
            .padding(.horizontal, 14)
            .frame(height: 34)
            .background(Capsule().fill(selected ? Theme.ink(scheme) : Theme.raised(scheme)))
        }
        .buttonStyle(Pressable())
    }
}

extension Color {
    init(hex: UInt32) {
        self.init(red: Double((hex >> 16) & 0xFF) / 255, green: Double((hex >> 8) & 0xFF) / 255, blue: Double(hex & 0xFF) / 255)
    }
}

// MARK: Soft look: pale dotted pages, soft grey cards with a white inner glow, feathered colour tiles.

extension Theme {
    static let green = Color(hex: 0x43B257)
    static let pink = Color(hex: 0xEF5A92)
    static func softFill(_ s: ColorScheme) -> Color { s == .dark ? Color(hex: 0x1E1F20) : Color(hex: 0xE8EAEA) }
    static func softText(_ s: ColorScheme) -> Color { s == .dark ? Color(hex: 0xEDEDED) : Color(hex: 0x2A2A2C) }
    static func softGrey(_ s: ColorScheme) -> Color { s == .dark ? Color(hex: 0x7C7E80) : Color(hex: 0xA3A5A6) }
}

// A pale page with a fine dot grid (near black in dark mode).
struct DotPage: View {
    var pitch: CGFloat = 24
    var base: UInt32 = 0xE3E5E5
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let dot = scheme == .dark ? Color.white.opacity(0.06) : Color.black.opacity(pitch < 12 ? 0.05 : 0.07)
        let r: CGFloat = pitch < 12 ? 0.7 : 0.9
        Canvas { context, size in
            var dots = Path()
            var y = pitch / 2
            while y < size.height {
                var x = pitch / 2
                while x < size.width {
                    dots.addEllipse(in: CGRect(x: x - r, y: y - r, width: r * 2, height: r * 2))
                    x += pitch
                }
                y += pitch
            }
            context.fill(dots, with: .color(dot))
        }
        .background(scheme == .dark ? Color(hex: 0x0E0F10) : Color(hex: base))
        .ignoresSafeArea()
    }
}

// Soft grey fill, a white glow just inside the edge, a bright top line and a faint shadow.
struct Soft: ViewModifier {
    var radius: CGFloat
    var fill: AnyShapeStyle?
    @Environment(\.colorScheme) private var scheme

    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        let light = scheme != .dark
        content
            .background(shape.fill(fill ?? AnyShapeStyle(Theme.softFill(scheme))))
            .overlay(shape.strokeBorder(.white.opacity(light ? 0.85 : 0.05), lineWidth: 8).blur(radius: 8).clipShape(shape))
            .overlay(shape.strokeBorder(LinearGradient(colors: [.white.opacity(light ? 1 : 0.12), .clear],
                                                       startPoint: .top, endPoint: .center), lineWidth: 1))
            .shadow(color: .black.opacity(light ? 0.045 : 0.35), radius: 13, y: 10)
    }
}

extension View {
    func soft(_ radius: CGFloat) -> some View { modifier(Soft(radius: radius, fill: nil)) }
    func soft<S: ShapeStyle>(_ radius: CGFloat, fill: S) -> some View { modifier(Soft(radius: radius, fill: AnyShapeStyle(fill))) }
}

// A colour tile that fades from a deep centre to a pale edge, feathered by a white inner glow.
struct Feather: View {
    let centre: Color
    let edge: Color
    var radius: CGFloat = 40

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        shape
            .fill(RadialGradient(colors: [centre, edge], center: UnitPoint(x: 0.4, y: 0.62), startRadius: 0, endRadius: 140))
            .overlay(shape.strokeBorder(.white.opacity(0.9), lineWidth: 12).blur(radius: 10).clipShape(shape))
            .overlay(shape.strokeBorder(Color(hex: 0xFFF4C4).opacity(0.7), lineWidth: 3).blur(radius: 2)
                .mask { LinearGradient(colors: [.white, .clear], startPoint: .top, endPoint: .center) }.clipShape(shape))
            .shadow(color: centre.opacity(0.22), radius: 18, y: 10)
    }
}

// A round soft button.
struct SoftCircle: View {
    let symbol: String
    var size: CGFloat = 58
    var tint: Color?
    let action: () -> Void
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        Button {
            haptic()
            action()
        } label: {
            Image(systemName: symbol)
                .font(.system(size: size * 0.3))
                .foregroundStyle(tint ?? Theme.softText(scheme))
                .frame(width: size, height: size)
                .soft(size / 2, fill: scheme == .dark ? Theme.softFill(scheme) : Color(hex: 0xECECEC))
        }
        .buttonStyle(Pressable())
    }
}

// The pastel wash behind the remote's lower half: lavender, rose, butter, then green.
struct Wash: View {
    @Environment(\.colorScheme) private var scheme
    var body: some View {
        LinearGradient(stops: [
            .init(color: Color(hex: 0xD9C7EE).opacity(0), location: 0),
            .init(color: Color(hex: 0xD9C7EE), location: 0.14),
            .init(color: Color(hex: 0xE9C9C4), location: 0.36),
            .init(color: Color(hex: 0xE6DCA6), location: 0.56),
            .init(color: Color(hex: 0x8FCF8A), location: 0.8),
            .init(color: Color(hex: 0x4FAE5C), location: 1),
        ], startPoint: .top, endPoint: .bottom)
        .opacity(scheme == .dark ? 0.75 : 1)
        .ignoresSafeArea()
    }
}
