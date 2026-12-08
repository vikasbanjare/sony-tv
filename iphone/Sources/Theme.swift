import SwiftUI
import UIKit

// The look: a calm, smooth page with a few soft pools of colour behind clear glass cards (Liquid
// Glass on iOS 26, frosted glass before that), thin regular-weight type and thin line icons. No grain,
// no moving gradients. The remote's colours are greens and blues; the Lights panel's are warm.
// It follows the iPhone's Light/Dark setting.
enum Theme {
    static let lime = Color(hex: 0xC8F03C)       // the one accent: the volume tape, mute on
    static let live = Color(hex: 0x6FD34F)       // the "On" light
    static let neon = live                       // (app tint)
    static let amber = Color(hex: 0xFFB23F)      // the Lights panel's accent
    static let radius: CGFloat = 32               // every card

    static func ink(_ scheme: ColorScheme) -> Color { scheme == .dark ? .white : Color(hex: 0x1F2124) }
    static func soft(_ scheme: ColorScheme) -> Color { scheme == .dark ? .white.opacity(0.55) : Color(hex: 0x8A8D91) }
    static func pill(_ scheme: ColorScheme) -> Color { scheme == .dark ? .white.opacity(0.09) : Color.black.opacity(0.05) }
}

// The page: a smooth gradient with three large, very soft pools of colour, so the glass has something
// to bend. Drawn once (no animation, no noise).
struct Backdrop: View {
    enum Mood { case remote, lights }
    var mood: Mood = .remote
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let dark = scheme == .dark
        let pools = Self.pools(mood, dark)
        GeometryReader { geo in
            let w = geo.size.width
            let h = geo.size.height
            ZStack {
                LinearGradient(colors: dark ? [Color(hex: 0x080A0C), Color(hex: 0x0C1013)]
                                            : [Color(hex: 0xF6F7F8), Color(hex: 0xEAECEF)],
                               startPoint: .top, endPoint: .bottom)
                Ellipse().fill(pools[0]).frame(width: w * 1.2, height: h * 0.45).position(x: w * 0.1, y: h * 0.06)
                Ellipse().fill(pools[1]).frame(width: w * 1.1, height: h * 0.42).position(x: w * 1.0, y: h * 0.55)
                Ellipse().fill(pools[2]).frame(width: w * 1.1, height: h * 0.4).position(x: w * 0.05, y: h * 1.02)
            }
            .blur(radius: 70)
            .drawingGroup()
        }
        .ignoresSafeArea()
    }

    private static func pools(_ mood: Mood, _ dark: Bool) -> [Color] {
        switch (mood, dark) {
        case (.remote, true):
            return [Color(hex: 0x1E6B47).opacity(0.55), Color(hex: 0x1C3F78).opacity(0.5), Color(hex: 0x3F6E1E).opacity(0.4)]
        case (.remote, false):
            return [Color(hex: 0xC9EED6), Color(hex: 0xD3E2F8), Color(hex: 0xE4F4C4)]
        case (.lights, true):
            return [Color(hex: 0x9A5312).opacity(0.6), Color(hex: 0x4B2A86).opacity(0.55), Color(hex: 0x8A2A55).opacity(0.45)]
        case (.lights, false):
            return [Color(hex: 0xFFE0BC), Color(hex: 0xE5DAFB), Color(hex: 0xFBD7E5)]
        }
    }
}

// A card: clear glass with a fine rim of light. "fill" tints it (Mute on, a light that's on).
struct Card: ViewModifier {
    var radius: CGFloat
    var fill: Color?

    func body(content: Content) -> some View {
        content.liquidGlass(in: RoundedRectangle(cornerRadius: radius, style: .continuous), tint: fill)
    }
}

extension View {
    func card(_ radius: CGFloat = Theme.radius, fill: Color? = nil) -> some View {
        modifier(Card(radius: radius, fill: fill))
    }

    func surface(_ radius: CGFloat) -> some View { card(radius) }

    // Liquid Glass (iOS 26): see-through and light-bending; "clear" is the most see-through kind, the
    // other is frosted a little more (for small things with text on them). Older iOS or Xcode: frosted
    // glass with a rim of light.
    @ViewBuilder
    func liquidGlass<S: Shape>(in shape: S, interactive: Bool = false, clear: Bool = true, tint: Color? = nil) -> some View {
        #if compiler(>=6.2)
        if #available(iOS 26.0, *) {
            self.glassEffect(glassStyle(interactive: interactive, clear: clear, tint: tint), in: shape)
        } else {
            self.modifier(FrostedGlass(shape: shape, clear: clear, tint: tint))
        }
        #else
        self.modifier(FrostedGlass(shape: shape, clear: clear, tint: tint))
        #endif
    }
}

#if compiler(>=6.2)
@available(iOS 26.0, *)
private func glassStyle(interactive: Bool, clear: Bool, tint: Color?) -> Glass {
    var glass = clear ? Glass.clear : Glass.regular
    if let tint { glass = glass.tint(tint) }
    if interactive { glass = glass.interactive() }
    return glass
}
#endif

struct FrostedGlass<S: Shape>: ViewModifier {
    @Environment(\.colorScheme) private var scheme
    let shape: S
    var clear = true
    let tint: Color?

    func body(content: Content) -> some View {
        let dark = scheme == .dark
        content
            .background {
                ZStack {
                    shape.fill(clear ? AnyShapeStyle(Material.ultraThinMaterial) : AnyShapeStyle(Material.thinMaterial))
                        .opacity(clear ? 0.75 : 1)
                    shape.fill(LinearGradient(colors: [.white.opacity(dark ? 0.10 : 0.45), .white.opacity(dark ? 0.02 : 0.12)],
                                              startPoint: .top, endPoint: .bottom))
                    if let tint { shape.fill(tint) }
                }
            }
            .overlay(shape.stroke(LinearGradient(colors: [.white.opacity(dark ? 0.35 : 0.95), .white.opacity(dark ? 0.04 : 0.25),
                                                          .white.opacity(dark ? 0.14 : 0.6)],
                                                 startPoint: .topLeading, endPoint: .bottomTrailing), lineWidth: 1))
            .shadow(color: .black.opacity(dark ? 0.3 : 0.07), radius: 20, y: 10)
    }
}

// The touch pad: one smooth green gradient with a soft light from the top. No noise.
struct PadGlow: View {
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let dark = scheme == .dark
        ZStack {
            LinearGradient(colors: dark ? [Color(hex: 0x1B6B43), Color(hex: 0x0E3B2A)]
                                        : [Color(hex: 0x4CC277), Color(hex: 0x2E9A5C)],
                           startPoint: .topLeading, endPoint: .bottomTrailing)
            RadialGradient(colors: [.white.opacity(dark ? 0.12 : 0.28), .white.opacity(0)],
                           center: .topLeading, startRadius: 0, endRadius: 420)
        }
        .opacity(0.94)
    }
}

extension Color {
    init(hex: UInt32) {
        self.init(red: Double((hex >> 16) & 0xFF) / 255, green: Double((hex >> 8) & 0xFF) / 255,
                  blue: Double(hex & 0xFF) / 255)
    }
}
