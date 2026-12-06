import SwiftUI
import UIKit

// The look, taken from the reference designs:
//   light: a calm light-grey page, off-white cards with wide soft shadows, regular-weight dark grey
//          type, thin line icons in white circles, grey pills, and one soft gradient (the touch pad)
//          with dots pressed into it. A small lime dot is the only accent.
//   dark:  near-black green, the same layout in frosted Liquid Glass with thin white type.
// It follows the iPhone's Light/Dark setting.
enum Theme {
    static let lime = Color(hex: 0xC8F03C)       // the one accent: slider knob, mute on
    static let live = Color(hex: 0x6FD34F)       // the "On" light
    static let neon = live                       // (app tint)
    static let radius: CGFloat = 32               // every card

    static func ink(_ scheme: ColorScheme) -> Color { scheme == .dark ? .white : Color(hex: 0x262626) }
    static func soft(_ scheme: ColorScheme) -> Color { scheme == .dark ? .white.opacity(0.55) : Color(hex: 0x9B9B9B) }
    static func pill(_ scheme: ColorScheme) -> Color { scheme == .dark ? .white.opacity(0.09) : Color(hex: 0xEBEBE9) }
}

// The page: flat light grey with a little light from the top, or near-black with slow deep greens.
struct Backdrop: View {
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        Group {
            if scheme == .dark {
                if #available(iOS 18.0, *) {
                    TimelineView(.animation(minimumInterval: 1.0 / 30)) { context in
                        MeshGradient(width: 3, height: 3,
                                     points: Self.points(context.date.timeIntervalSinceReferenceDate),
                                     colors: Self.dark)
                    }
                } else {
                    ZStack {
                        Color(hex: 0x050806)
                        Circle().fill(Color(hex: 0x1E5A2C)).frame(width: 520).blur(radius: 120).offset(x: -150, y: -280)
                        Circle().fill(Color(hex: 0x0F3A1C)).frame(width: 480).blur(radius: 120).offset(x: 170, y: 240)
                    }
                }
            } else {
                ZStack {
                    LinearGradient(colors: [Color(hex: 0xF0F0EE), Color(hex: 0xE5E5E3)], startPoint: .top, endPoint: .bottom)
                    RadialGradient(colors: [.white.opacity(0.7), .white.opacity(0)], center: .top, startRadius: 0, endRadius: 420)
                }
            }
        }
        .overlay(Grain().opacity(scheme == .dark ? 0.3 : 0.16).allowsHitTesting(false))
        .ignoresSafeArea()
    }

    private static func points(_ t: Double) -> [SIMD2<Float>] {
        func drift(_ speed: Double, _ reach: Double, _ phase: Double = 0) -> Float {
            Float(0.5 + reach * sin(t * speed + phase))
        }
        return [
            SIMD2(0, 0), SIMD2(drift(0.13, 0.20), 0), SIMD2(1, 0),
            SIMD2(0, drift(0.11, 0.14, 1)), SIMD2(drift(0.09, 0.18, 2), drift(0.12, 0.16, 3)), SIMD2(1, drift(0.10, 0.15, 4)),
            SIMD2(0, 1), SIMD2(drift(0.14, 0.20, 5), 1), SIMD2(1, 1),
        ]
    }

    private static let dark: [Color] = [
        Color(hex: 0x040705), Color(hex: 0x0C2C17), Color(hex: 0x050906),
        Color(hex: 0x123A20), Color(hex: 0x1D4F2B), Color(hex: 0x0A1B10),
        Color(hex: 0x061008), Color(hex: 0x26380F), Color(hex: 0x030504),
    ]
}

// A card. Light: solid off-white with a wide soft shadow and a hairline of light on top. Dark: glass.
struct Card: ViewModifier {
    @Environment(\.colorScheme) private var scheme
    var radius: CGFloat
    var fill: Color?

    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        if scheme == .dark {
            content.liquidGlass(in: shape, tint: fill)
        } else {
            content
                .background(shape.fill(fill ?? Color(hex: 0xF7F7F6)))
                .overlay(shape.strokeBorder(Color.white, lineWidth: 1))
                .shadow(color: .black.opacity(0.06), radius: 22, y: 14)
                .shadow(color: .black.opacity(0.04), radius: 1.5, y: 1)
        }
    }
}

extension View {
    func card(_ radius: CGFloat = Theme.radius, fill: Color? = nil) -> some View {
        modifier(Card(radius: radius, fill: fill))
    }

    func surface(_ radius: CGFloat) -> some View { card(radius) }

    // Liquid Glass (iOS 26): see-through and light-bending. Older iOS or Xcode: frosted with a rim.
    @ViewBuilder
    func liquidGlass<S: Shape>(in shape: S, interactive: Bool = false, tint: Color? = nil) -> some View {
        #if compiler(>=6.2)
        if #available(iOS 26.0, *) {
            self.glassEffect(glassStyle(interactive: interactive, tint: tint), in: shape)
        } else {
            self.modifier(FrostedGlass(shape: shape, tint: tint))
        }
        #else
        self.modifier(FrostedGlass(shape: shape, tint: tint))
        #endif
    }
}

#if compiler(>=6.2)
@available(iOS 26.0, *)
private func glassStyle(interactive: Bool, tint: Color?) -> Glass {
    var glass = Glass.regular
    if let tint { glass = glass.tint(tint) }
    if interactive { glass = glass.interactive() }
    return glass
}
#endif

struct FrostedGlass<S: Shape>: ViewModifier {
    @Environment(\.colorScheme) private var scheme
    let shape: S
    let tint: Color?

    func body(content: Content) -> some View {
        content
            .background {
                if let tint {
                    shape.fill(tint)
                } else {
                    shape.fill(.ultraThinMaterial)
                }
            }
            .overlay(shape.stroke(LinearGradient(colors: [.white.opacity(scheme == .dark ? 0.3 : 0.95), .white.opacity(0.06)],
                                                 startPoint: .top, endPoint: .bottom), lineWidth: 1))
            .shadow(color: .black.opacity(scheme == .dark ? 0.35 : 0.08), radius: 16, y: 8)
    }
}

// The touch pad's gradient: deep green easing into pale leaf green, like the reference's green card.
struct PadGlow: View {
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let dark = scheme == .dark
        ZStack {
            LinearGradient(colors: dark ? [Color(hex: 0x0D3A1B), Color(hex: 0x17602D), Color(hex: 0x2C8A3D)]
                                        : [Color(hex: 0x2A9A43), Color(hex: 0x58B84D), Color(hex: 0xBFE2A4)],
                           startPoint: .topLeading, endPoint: .bottomTrailing)
            Circle().fill(Color(hex: dark ? 0x5CC24E : 0xEAF6D9).opacity(dark ? 0.45 : 0.75))
                .frame(width: 280).blur(radius: 80).offset(x: 120, y: 140)
            Circle().fill(Color(hex: dark ? 0x08240F : 0x1C8A37).opacity(0.8))
                .frame(width: 260).blur(radius: 80).offset(x: -130, y: -120)
        }
    }
}

// Fine film grain, laid over gradients so they feel printed rather than flat.
struct Grain: View {
    var body: some View {
        Image(uiImage: Grain.texture)
            .resizable(resizingMode: .tile)
            .blendMode(.overlay)
    }

    static let texture: UIImage = {
        let side = 160
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        return UIGraphicsImageRenderer(size: CGSize(width: side, height: side), format: format).image { context in
            for y in 0..<side {
                for x in 0..<side {
                    let v = CGFloat.random(in: 0...1)
                    UIColor(white: v > 0.5 ? 1 : 0, alpha: abs(v - 0.5) * 0.55).setFill()
                    context.fill(CGRect(x: x, y: y, width: 1, height: 1))
                }
            }
        }
    }()
}

// Numbers drawn as LED-style dots on a 5×7 grid, like a stadium scoreboard.
struct DotDigits: View {
    let text: String
    var dot: CGFloat = 6
    var gap: CGFloat = 3
    var color: Color = .white

    var body: some View {
        let cell = dot + gap
        let chars = Array(text)
        let width = CGFloat(chars.count) * 6 * cell - cell
        Canvas { context, _ in
            for (index, char) in chars.enumerated() {
                guard let rows = DotDigits.glyphs[char] else { continue }
                let left = CGFloat(index) * 6 * cell
                for (row, line) in rows.enumerated() {
                    for (column, bit) in line.enumerated() where bit == "#" {
                        let rect = CGRect(x: left + CGFloat(column) * cell, y: CGFloat(row) * cell, width: dot, height: dot)
                        context.fill(Path(ellipseIn: rect), with: .color(color))
                    }
                }
            }
        }
        .frame(width: max(1, width), height: 7 * cell - gap)
        .accessibilityLabel(text)
    }

    static let glyphs: [Character: [String]] = [
        "0": [" ### ", "#   #", "#  ##", "# # #", "##  #", "#   #", " ### "],
        "1": ["  #  ", " ##  ", "  #  ", "  #  ", "  #  ", "  #  ", " ### "],
        "2": [" ### ", "#   #", "    #", "   # ", "  #  ", " #   ", "#####"],
        "3": ["#####", "   # ", "  #  ", "   # ", "    #", "#   #", " ### "],
        "4": ["   # ", "  ## ", " # # ", "#  # ", "#####", "   # ", "   # "],
        "5": ["#####", "#    ", "#### ", "    #", "    #", "#   #", " ### "],
        "6": ["  ## ", " #   ", "#    ", "#### ", "#   #", "#   #", " ### "],
        "7": ["#####", "    #", "   # ", "  #  ", " #   ", " #   ", " #   "],
        "8": [" ### ", "#   #", "#   #", " ### ", "#   #", "#   #", " ### "],
        "9": [" ### ", "#   #", "#   #", " ####", "    #", "   # ", " ##  "],
        "-": ["     ", "     ", "     ", "#####", "     ", "     ", "     "],
    ]
}

extension Color {
    init(hex: UInt32) {
        self.init(red: Double((hex >> 16) & 0xFF) / 255, green: Double((hex >> 8) & 0xFF) / 255,
                  blue: Double(hex & 0xFF) / 255)
    }
}
