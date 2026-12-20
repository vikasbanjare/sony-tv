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

// MARK: Soft look: warm white pages with faint colour glows, white cards with a soft shadow, feathered colour tiles.

extension Theme {
    static let green = Color(hex: 0x43B257)
    static let pink = Color(hex: 0xEF5A92)
    // Apple's own system colours, so light and dark both look native.
    static func softFill(_ s: ColorScheme) -> Color { Color(uiColor: .secondarySystemGroupedBackground) }
    static func softText(_ s: ColorScheme) -> Color { Color(uiColor: .label) }
    static func softGrey(_ s: ColorScheme) -> Color { Color(uiColor: .secondaryLabel) }
}

// A warm white page with two faint glows (lavender top left, peach top right); near black in dark mode.
struct DotPage: View {
    var pitch: CGFloat = 24     // kept for callers; the page has no dots any more
    var base: UInt32 = 0xF7F5F1
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        // The plain system page, like Settings or Home: no glows, so the glass controls stand out.
        Color(uiColor: .systemGroupedBackground)
            .ignoresSafeArea()
    }
}

// A warm white fill, a bright top line, a hairline edge and a soft two-layer shadow.
struct Soft: ViewModifier {
    var radius: CGFloat
    var fill: AnyShapeStyle?
    @Environment(\.colorScheme) private var scheme

    func body(content: Content) -> some View {
        // A plain system card, like a Settings group: content sits on these, glass floats above.
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        content
            .background(shape.fill(fill ?? AnyShapeStyle(Theme.softFill(scheme))))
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
        // The colour, calm: a soft tint of it on the system card.
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        shape
            .fill(Color(uiColor: .secondarySystemGroupedBackground))
            .overlay(shape.fill(centre.opacity(0.24)))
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
                .font(.system(size: size * 0.32, weight: .medium))
                .foregroundStyle(tint ?? Theme.softText(scheme))
                .frame(width: size, height: size)
                .contentShape(Circle())
                .glass(size / 2)
        }
        .buttonStyle(Pressable())
    }
}
