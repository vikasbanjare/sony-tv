import SwiftUI

// The look, after the references: a soft grey page (black in dark mode) with pale cards, big
// grainy gradient cards ("Aura") carrying the numbers in dotted digits, fine tick rulers, frosted glass
// for floating controls, and one lime highlight for what's on. Light ink, thin type.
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

// The page: dark (or pale) with a few big, soft colour glows drifting slowly behind everything, so
// Apple's glass on top has light to bend.
struct Backdrop: View {
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 15)) { time in
            let t = time.date.timeIntervalSinceReferenceDate
            GeometryReader { geo in
                let w = geo.size.width, h = geo.size.height
                ZStack {
                    Theme.page(scheme)
                    blob(0x6F8FFF, size: w * 1.1).position(x: w * (0.2 + 0.08 * sin(t / 7)), y: h * (0.18 + 0.04 * cos(t / 9)))
                    blob(0xB46CF0, size: w * 0.9).position(x: w * (0.85 + 0.06 * cos(t / 8)), y: h * (0.5 + 0.05 * sin(t / 6)))
                    blob(0x4FD1B0, size: w * 0.8).position(x: w * (0.3 + 0.07 * sin(t / 10)), y: h * (0.88 + 0.03 * cos(t / 7)))
                }
            }
        }
        .ignoresSafeArea()
    }

    private func blob(_ hex: UInt32, size: CGFloat) -> some View {
        Circle()
            .fill(Color(hex: hex).opacity(scheme == .dark ? 0.32 : 0.28))
            .frame(width: size, height: size)
            .blur(radius: size * 0.28)
    }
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

// The big gradient cards: a soft mesh of colour that drifts slowly, a fine grain over it, a bright rim.
struct Aura: View {
    enum Palette { case mist, blossom, meadow, dusk, custom(Color) }
    var palette: Palette
    var radius: CGFloat = 38

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        TimelineView(.animation(minimumInterval: 1.0 / 20)) { time in
            let t = time.date.timeIntervalSinceReferenceDate
            let dx = Float(sin(t / 3.1)) * 0.08, dy = Float(cos(t / 3.7)) * 0.08
            MeshGradient(width: 3, height: 3, points: [
                [0, 0], [0.5, 0], [1, 0],
                [0, 0.5], [0.5 + dx, 0.55 + dy], [1, 0.5],
                [0, 1], [0.5, 1], [1, 1],
            ], colors: colors)
        }
        .overlay(Grain().blendMode(.overlay).opacity(0.5))
        .clipShape(shape)
        .overlay(shape.strokeBorder(LinearGradient(colors: [.white.opacity(0.5), .white.opacity(0.05)],
                                                   startPoint: .top, endPoint: .bottom), lineWidth: 1))
        .shadow(color: (colors[4]).opacity(0.3), radius: 22, y: 12)
    }

    private var colors: [Color] {
        switch palette {
        case .mist: return [0xCBD5E1, 0xD6D3E6, 0xC4CFE3, 0xA9BCDD, 0x6F8FC9, 0x9DB0DE, 0x5C79B8, 0x4A68A8, 0x7489C4].map { Color(hex: $0) }
        case .blossom: return [0xF6C9D3, 0xF4B6C6, 0xF3C3CF, 0xF5A2BB, 0xFF4F8B, 0xF88FB0, 0xF6B1C3, 0xF77EA4, 0xF5BCCB].map { Color(hex: $0) }
        case .meadow: return [0xF0B98C, 0xEBC184, 0xE8B48A, 0xB9CC6E, 0x7CC35A, 0xA9C96A, 0x2F9A3A, 0x1F8A2C, 0x3AA246].map { Color(hex: $0) }
        case .dusk: return [0xC9A57D, 0xD78AA0, 0xC49AB0, 0x9A7CC0, 0x3C4F8F, 0x7D6FB0, 0x0D1530, 0x03050C, 0x0D1530].map { Color(hex: $0) }
        case .custom(let c):
            // A light's live colour: pale at the top, full in the middle, deep at the foot.
            return [c.opacity(0.35), c.opacity(0.45), c.opacity(0.35), c.opacity(0.75), c, c.opacity(0.8),
                    c.opacity(0.9), c.opacity(0.95), c.opacity(0.9)].map { $0 }
        }
    }
}

// Fine film grain, drawn once.
struct Grain: View {
    var body: some View {
        Canvas { context, size in
            var seed: UInt64 = 0x9E3779B97F4A7C15
            func next() -> Double {
                seed = seed &* 6364136223846793005 &+ 1442695040888963407
                return Double(seed >> 33) / Double(1 << 31)
            }
            let count = Int(size.width * size.height / 14)
            for _ in 0..<count {
                let x = next() * size.width, y = next() * size.height
                context.fill(Path(CGRect(x: x, y: y, width: 1, height: 1)),
                             with: .color(next() > 0.5 ? .white.opacity(0.5) : .black.opacity(0.35)))
            }
        }
        .drawingGroup()
        .allowsHitTesting(false)
    }
}

// Numbers drawn in dots, 5 x 7 a digit, like the references.
struct DotDigits: View {
    let text: String
    var pitch: CGFloat = 8
    var color: Color = .white

    private static let glyphs: [Character: [String]] = [
        "0": ["01110", "10001", "10001", "10001", "10001", "10001", "01110"],
        "1": ["00100", "01100", "00100", "00100", "00100", "00100", "01110"],
        "2": ["01110", "10001", "00001", "00110", "01000", "10000", "11111"],
        "3": ["11110", "00001", "00001", "01110", "00001", "00001", "11110"],
        "4": ["00010", "00110", "01010", "10010", "11111", "00010", "00010"],
        "5": ["11111", "10000", "11110", "00001", "00001", "10001", "01110"],
        "6": ["00110", "01000", "10000", "11110", "10001", "10001", "01110"],
        "7": ["11111", "00001", "00010", "00100", "01000", "01000", "01000"],
        "8": ["01110", "10001", "10001", "01110", "10001", "10001", "01110"],
        "9": ["01110", "10001", "10001", "01111", "00001", "00010", "01100"],
        "-": ["00000", "00000", "00000", "11111", "00000", "00000", "00000"],
        "%": ["11001", "11010", "00010", "00100", "01000", "01011", "10011"],
    ]

    var body: some View {
        let chars = Array(text)
        Canvas { context, _ in
            for (n, ch) in chars.enumerated() {
                guard let rows = Self.glyphs[ch] else { continue }
                let left = CGFloat(n) * 6 * pitch
                for (j, row) in rows.enumerated() {
                    for (i, bit) in row.enumerated() where bit == "1" {
                        let r = pitch * 0.32
                        let c = CGPoint(x: left + (CGFloat(i) + 0.5) * pitch, y: (CGFloat(j) + 0.5) * pitch)
                        context.fill(Path(ellipseIn: CGRect(x: c.x - r, y: c.y - r, width: r * 2, height: r * 2)), with: .color(color))
                    }
                }
            }
        }
        .frame(width: max(pitch, CGFloat(chars.count) * 6 * pitch - pitch), height: 7 * pitch)
        .accessibilityLabel(text)
    }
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

// A small lime tag ("On"), grey when off.
struct Tag: View {
    let text: String
    var lit = true
    @Environment(\.colorScheme) private var scheme
    var body: some View {
        Text(text)
            .font(.system(size: 11, weight: .medium))
            .foregroundStyle(lit ? Color(hex: 0x1D1D1F) : Theme.soft(scheme))
            .padding(.horizontal, 8)
            .padding(.vertical, 3)
            .background(Capsule().fill(lit ? Theme.lime : Theme.raised(scheme)))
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
