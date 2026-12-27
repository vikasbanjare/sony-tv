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

// A slider in the iOS style: a thin track, the level filled in, a white knob. Tap or drag anywhere on it;
// a light tick every 10%. Changes as you drag.
@MainActor
struct SoftSlider: View {
    @Binding var value: Int
    var range: ClosedRange<Int> = 0...100
    @Environment(\.colorScheme) private var scheme
    @State private var dragging = false

    var body: some View {
        GeometryReader { geo in
            let knob: CGFloat = 26
            let span = CGFloat(range.upperBound - range.lowerBound)
            let f = CGFloat(min(max(value, range.lowerBound), range.upperBound) - range.lowerBound) / span
            let x = knob / 2 + (geo.size.width - knob) * f
            ZStack(alignment: .leading) {
                // Like the iOS slider: a thin system track, the tint filled in, a white knob.
                Capsule()
                    .fill(Color(uiColor: .tertiarySystemFill))
                    .frame(height: 6)
                Capsule()
                    .fill(Theme.softText(scheme))
                    .frame(width: max(6, x), height: 6)
                Circle()
                    .fill(Color.white)
                    .frame(width: knob, height: knob)
                    .shadow(color: .black.opacity(0.12), radius: 0.5, y: 0.5)
                    .shadow(color: .black.opacity(0.15), radius: 6, y: 3)
                    .scaleEffect(dragging ? 1.12 : 1)
                    .offset(x: x - knob / 2)
            }
            .frame(maxHeight: .infinity)
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { g in
                        if !dragging { dragging = true; haptic(.light) }
                        let p = min(1, max(0, (g.location.x - knob / 2) / max(1, geo.size.width - knob)))
                        let next = range.lowerBound + Int((p * span).rounded())
                        guard next != value else { return }
                        if next / 10 != value / 10 { tick() }
                        value = next
                    }
                    .onEnded { _ in dragging = false }
            )
            .animation(.spring(response: 0.25, dampingFraction: 0.8), value: dragging)
        }
        .frame(height: 34)
        .accessibilityElement()
        .accessibilityValue("\(value)")
        .accessibilityAdjustableAction { direction in
            switch direction {
            case .increment: value = min(range.upperBound, value + 5)
            case .decrement: value = max(range.lowerBound, value - 5)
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

// MARK: The look: a soft grey page (near black at night), milky glass buttons, slabs with a bright top
// edge, feathered colour tiles, dot-matrix numbers and dotted level meters. Green for what's on.

enum Look {
    static func page(_ s: ColorScheme) -> Color { s == .dark ? Color(hex: 0x0E0F0F) : Color(hex: 0xEBEBEC) }
    static func ink(_ s: ColorScheme) -> Color { s == .dark ? Color(hex: 0xEDEDEF) : Color(hex: 0x1E1E20) }
    static func mute(_ s: ColorScheme) -> Color { s == .dark ? Color(hex: 0x9A9AA0) : Color(hex: 0x6E6E73) }
    static func green(_ s: ColorScheme) -> Color { s == .dark ? Color(hex: 0x34C25E) : Color(hex: 0x1FA64A) }
    static func slab(_ s: ColorScheme) -> [Color] {
        s == .dark ? [Color(hex: 0x1B1C1D), Color(hex: 0x171819)] : [Color(hex: 0xF6F6F7), Color(hex: 0xF1F1F2)]
    }
    // The touch pad: a faint cool tint at night so it reads as glass on the black page.
    static func pad(_ s: ColorScheme) -> [Color] {
        s == .dark ? [Color(hex: 0x1F2528), Color(hex: 0x15181A)] : [Color(hex: 0xF7F7F8), Color(hex: 0xEFEFF1)]
    }
    static func edge(_ s: ColorScheme) -> Color { s == .dark ? Color(red: 0.75, green: 0.88, blue: 1).opacity(0.16) : .white }
    static func dot(_ s: ColorScheme) -> Color { (s == .dark ? Color.white : Color(hex: 0x1E1E20)).opacity(s == .dark ? 0.14 : 0.13) }
    // Text on a coloured tile, and the little chips on it.
    static func onTile(_ s: ColorScheme) -> Color { s == .dark ? .white.opacity(0.82) : Color(hex: 0x1E1E20).opacity(0.65) }
    static func chip(_ s: ColorScheme) -> Color { s == .dark ? .black.opacity(0.28) : .white.opacity(0.72) }
    static func chipInk(_ s: ColorScheme) -> Color { s == .dark ? .white : Color(hex: 0x1E1E20) }
    static let volume = LinearGradient(stops: [.init(color: Color(hex: 0x178F3E), location: 0), .init(color: Color(hex: 0x2FB052), location: 0.45),
                                               .init(color: Color(hex: 0x6FCB63), location: 0.8), .init(color: Color(hex: 0xA6DE86), location: 1)],
                                       startPoint: .leading, endPoint: .trailing)
    // Lamp tiles, in turn: teal, blue, green. Each: deep centre to pale edge.
    static let lamps: [[Color]] = [
        [Color(hex: 0x139C8E), Color(hex: 0x35BBA8), Color(hex: 0x93DCCB), Color(hex: 0xDDEFEA)],
        [Color(hex: 0x2E5FD6), Color(hex: 0x4F7FE6), Color(hex: 0x9DB6F0), Color(hex: 0xDFE6F6)],
        [Color(hex: 0x1E9E45), Color(hex: 0x46C25E), Color(hex: 0xA9DE7E), Color(hex: 0xE6EFC6)],
    ]
}

extension Theme {
    static let green = Color(hex: 0x1FA64A)
    static let pink = Color(hex: 0xEF5A92)
    static func softFill(_ s: ColorScheme) -> Color { Look.slab(s)[0] }
    static func softText(_ s: ColorScheme) -> Color { Look.ink(s) }
    static func softGrey(_ s: ColorScheme) -> Color { Look.mute(s) }
}

// The page: soft grey, near black at night.
struct DotPage: View {
    var pitch: CGFloat = 24     // kept for callers
    var base: UInt32 = 0xEBEBEC
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        Look.page(scheme).ignoresSafeArea()
    }
}

// A slab: a light top-to-bottom fill, a bright top edge and a soft shadow under it.
struct Soft: ViewModifier {
    var radius: CGFloat
    var fill: AnyShapeStyle?
    @Environment(\.colorScheme) private var scheme

    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        content
            .background {
                shape.fill(fill ?? AnyShapeStyle(LinearGradient(colors: Look.slab(scheme), startPoint: .top, endPoint: .bottom)))
                    .overlay(shape.strokeBorder(LinearGradient(colors: [Look.edge(scheme), .clear], startPoint: .top, endPoint: .center),
                                                lineWidth: 1.2))
                    .shadow(color: .black.opacity(scheme == .dark ? 0.5 : 0.1), radius: 18, y: 12)
            }
    }
}

extension View {
    func soft(_ radius: CGFloat) -> some View { modifier(Soft(radius: radius, fill: nil)) }
    func soft<S: ShapeStyle>(_ radius: CGFloat, fill: S) -> some View { modifier(Soft(radius: radius, fill: AnyShapeStyle(fill))) }
}

// A colour tile that fades from a deep corner glow to the page colour, feathered by an inner glow.
struct GlowTile: View {
    let colors: [Color]     // deep, mid, pale, palest
    var radius: CGFloat = 32
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        GeometryReader { geo in
            let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
            let page = Look.page(scheme)
            let last = scheme == .dark ? colors[2].opacity(0.33) : colors[3]
            shape
                .fill(RadialGradient(stops: [.init(color: colors[0], location: 0), .init(color: colors[1], location: 0.35),
                                             .init(color: colors[2], location: 0.62), .init(color: last, location: 0.85),
                                             .init(color: page, location: 1)],
                                     center: UnitPoint(x: 0.2, y: 1), startRadius: 0,
                                     endRadius: max(geo.size.width, geo.size.height) * 1.15))
                .overlay(shape.stroke(page.opacity(scheme == .dark ? 0.8 : 0.85), lineWidth: 26).blur(radius: 13))
                .clipShape(shape)
        }
    }
}

// Kept for the sync screen: a feathered tile in one colour.
struct Feather: View {
    let centre: Color
    let edge: Color
    var radius: CGFloat = 40

    var body: some View {
        GlowTile(colors: [centre, centre.opacity(0.85), centre.opacity(0.5), centre.opacity(0.25)], radius: radius)
    }
}

// A round milky glass button.
struct SoftCircle: View {
    let symbol: String
    var size: CGFloat = 58
    var tint: Color?
    var selected = false
    let action: () -> Void
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        Button {
            haptic()
            action()
        } label: {
            Image(systemName: symbol)
                .font(.system(size: size * 0.32, weight: .medium))
                .foregroundStyle(selected ? Look.page(scheme) : (tint ?? Look.ink(scheme)))
                .frame(width: size, height: size)
                .background { if selected { Circle().fill(Look.ink(scheme)) } }
                .contentShape(Circle())
                .glass(size / 2)
        }
        .buttonStyle(Pressable())
    }
}

// Numbers drawn as 5×7 dots, like an old LED sign.
struct DotDigits: View {
    let text: String
    var dot: CGFloat = 4
    var gap: CGFloat = 2.6
    var color: Color = .white

    private static let glyphs: [Character: [String]] = [
        "0": ["01110", "10001", "10001", "10001", "10001", "10001", "01110"], "1": ["00100", "01100", "00100", "00100", "00100", "00100", "01110"],
        "2": ["01110", "10001", "00001", "00010", "00100", "01000", "11111"], "3": ["11110", "00001", "00001", "01110", "00001", "00001", "11110"],
        "4": ["00010", "00110", "01010", "10010", "11111", "00010", "00010"], "5": ["11111", "10000", "11110", "00001", "00001", "10001", "01110"],
        "6": ["00110", "01000", "10000", "11110", "10001", "10001", "01110"], "7": ["11111", "00001", "00010", "00100", "01000", "01000", "01000"],
        "8": ["01110", "10001", "10001", "01110", "10001", "10001", "01110"], "9": ["01110", "10001", "10001", "01111", "00001", "00010", "01100"],
        "-": ["00000", "00000", "00000", "11111", "00000", "00000", "00000"],
    ]

    var body: some View {
        let step = dot + gap
        let chars = Array(text).filter { Self.glyphs[$0] != nil }
        let width = chars.isEmpty ? 0 : CGFloat(chars.count) * 6 * step - step - gap
        Canvas { context, _ in
            for (i, ch) in chars.enumerated() {
                guard let rows = Self.glyphs[ch] else { continue }
                let left = CGFloat(i) * 6 * step
                for (r, row) in rows.enumerated() {
                    for (c, v) in row.enumerated() where v == "1" {
                        context.fill(Path(ellipseIn: CGRect(x: left + CGFloat(c) * step, y: CGFloat(r) * step, width: dot, height: dot)),
                                     with: .color(color))
                    }
                }
            }
        }
        .frame(width: width, height: 7 * step - gap)
        .accessibilityElement()
        .accessibilityLabel(text)
    }
}

// A row of dotted columns: full up to the level, a single dot after it.
struct DotBar: View {
    let count: Int
    let lit: Int
    var dot: CGFloat = 3
    var gap: CGFloat = 3.6
    var rows = 3
    var color: Color = .white

    var body: some View {
        let step = dot + gap
        Canvas { context, _ in
            for i in 0..<count {
                let on = i < lit
                for r in 0..<rows {
                    let shown = on || r == rows - 1
                    let opacity = on ? 1 : (shown ? 0.4 : 0.12)
                    context.fill(Path(ellipseIn: CGRect(x: CGFloat(i) * step, y: CGFloat(r) * step, width: dot, height: dot)),
                                 with: .color(color.opacity(opacity)))
                }
            }
        }
        .frame(width: CGFloat(count) * step - gap, height: CGFloat(rows) * step - gap)
    }
}

// A dotted level you drag or tap anywhere along, with a white knob at the level. Changes as you drag.
@MainActor
struct DotMeter: View {
    @Binding var value: Int
    var range: ClosedRange<Int> = 0...100
    var dot: CGFloat = 3
    var gap: CGFloat = 3.6
    var color: Color = .white
    var touched: () -> Void = {}
    @State private var dragging = false

    var body: some View {
        GeometryReader { geo in
            let step = dot + gap
            let count = max(8, Int((geo.size.width + gap) / step))
            let span = CGFloat(range.upperBound - range.lowerBound)
            let f = CGFloat(min(max(value, range.lowerBound), range.upperBound) - range.lowerBound) / max(1, span)
            let lit = Int((f * CGFloat(count)).rounded())
            ZStack(alignment: .leading) {
                DotBar(count: count, lit: lit, dot: dot, gap: gap, color: color)
                Circle()
                    .fill(Color.white)
                    .frame(width: 24, height: 24)
                    .shadow(color: .black.opacity(0.1), radius: 0.5)
                    .shadow(color: .black.opacity(0.25), radius: 4, y: 3)
                    .scaleEffect(dragging ? 1.15 : 1)
                    .offset(x: max(0, CGFloat(lit) * step - gap / 2) - 12)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { g in
                        if !dragging { dragging = true; haptic(.light); touched() }
                        let p = min(1, max(0, g.location.x / max(1, geo.size.width)))
                        let next = range.lowerBound + Int((p * span).rounded())
                        guard next != value else { return }
                        if next / 10 != value / 10 { tick() }
                        value = next
                    }
                    .onEnded { _ in dragging = false }
            )
            .animation(.spring(response: 0.25, dampingFraction: 0.8), value: dragging)
        }
        .frame(height: 40)
        .accessibilityElement()
        .accessibilityValue("\(value)")
        .accessibilityAdjustableAction { direction in
            switch direction {
            case .increment: value = min(range.upperBound, value + 5)
            case .decrement: value = max(range.lowerBound, value - 5)
            @unknown default: break
            }
        }
    }
}
