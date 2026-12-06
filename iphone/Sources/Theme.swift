import SwiftUI
import UIKit

// The look: soft grey with big white cards in light mode, deep-green frosted glass in dark mode,
// a glowing green → lime → orange gradient for the volume card, numbers drawn in LED-style dots,
// and a neon green accent. It follows the iPhone's Light/Dark setting.
enum Theme {
    static let neon = Color(hex: 0x34E065)
    // One corner radius for every card, so they line up as a family.
    static let radius: CGFloat = 30

    static func ink(_ scheme: ColorScheme) -> Color {
        scheme == .dark ? .white : Color(hex: 0x1C1C1E)
    }

    // Round and pill buttons.
    static func key(_ scheme: ColorScheme, pressed: Bool = false) -> Color {
        if scheme == .dark { return Color.white.opacity(pressed ? 0.20 : 0.10) }
        return pressed ? Color(hex: 0xEDEDEA) : .white
    }

    static func keyStroke(_ scheme: ColorScheme) -> Color {
        scheme == .dark ? Color.white.opacity(0.09) : Color.black.opacity(0.05)
    }
}

// The page behind everything: a soft, slowly moving colour field the glass bends and blurs. Pastel
// mint, peach and lavender in light mode; deep greens in dark mode. (iOS 17 gets still glows.)
struct Backdrop: View {
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        Group {
            if #available(iOS 18.0, *) {
                TimelineView(.animation(minimumInterval: 1.0 / 30)) { context in
                    MeshGradient(width: 3, height: 3,
                                 points: Self.points(context.date.timeIntervalSinceReferenceDate),
                                 colors: scheme == .dark ? Self.dark : Self.light)
                }
            } else {
                StillBackdrop()
            }
        }
        .overlay(Grain().opacity(scheme == .dark ? 0.35 : 0.25).allowsHitTesting(false))
        .ignoresSafeArea()
    }

    // The middle points drift slowly, so the colours breathe.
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

    private static let light: [Color] = [
        Color(hex: 0xF6F4EF), Color(hex: 0xDDF5E4), Color(hex: 0xFBE9D8),
        Color(hex: 0xD4F0DD), Color(hex: 0xF7F6F1), Color(hex: 0xFFE0C4),
        Color(hex: 0xE7E2FA), Color(hex: 0xF2EEE5), Color(hex: 0xD6EFE4),
    ]
    private static let dark: [Color] = [
        Color(hex: 0x040705), Color(hex: 0x0C2C17), Color(hex: 0x050906),
        Color(hex: 0x123A20), Color(hex: 0x1D4F2B), Color(hex: 0x0A1B10),
        Color(hex: 0x061008), Color(hex: 0x26380F), Color(hex: 0x030504),
    ]
}

private struct StillBackdrop: View {
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        ZStack {
            if scheme == .dark {
                Color(hex: 0x050806)
                Circle().fill(Color(hex: 0x1E5A2C)).frame(width: 520).blur(radius: 120).offset(x: -150, y: -280)
                Circle().fill(Color(hex: 0x0F3A1C)).frame(width: 480).blur(radius: 120).offset(x: 170, y: 240)
            } else {
                LinearGradient(colors: [Color(hex: 0xF5F5F3), Color(hex: 0xE6E6E3)], startPoint: .top, endPoint: .bottom)
                Circle().fill(Color(hex: 0xCDF3C4).opacity(0.6)).frame(width: 420).blur(radius: 110).offset(x: -160, y: -320)
                Circle().fill(Color(hex: 0xFFD9B3).opacity(0.5)).frame(width: 380).blur(radius: 110).offset(x: 170, y: 330)
            }
        }
    }
}

// Liquid Glass: Apple's see-through, light-bending material (iOS 26). On older iOS, or when built
// with an older Xcode, a frosted material with a bright rim stands in.
extension View {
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

    // Cards and pills.
    func surface(_ radius: CGFloat) -> some View {
        liquidGlass(in: RoundedRectangle(cornerRadius: radius, style: .continuous))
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
            .overlay(shape.stroke(LinearGradient(colors: [.white.opacity(scheme == .dark ? 0.35 : 0.95), .white.opacity(0.06)],
                                                 startPoint: .top, endPoint: .bottom), lineWidth: 1))
            .shadow(color: .black.opacity(scheme == .dark ? 0.35 : 0.08), radius: 16, y: 8)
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

// The glowing gradient behind the volume card.
struct Glow: View {
    var body: some View {
        ZStack {
            LinearGradient(colors: [Color(hex: 0x24A845), Color(hex: 0xB9DE4C), Color(hex: 0xFF9A2E)],
                           startPoint: .bottomLeading, endPoint: .topTrailing)
            Circle().fill(Color(hex: 0xFF7A1A)).frame(width: 240).blur(radius: 60).offset(x: 140, y: 60)
            Circle().fill(Color(hex: 0x16983F)).frame(width: 220).blur(radius: 60).offset(x: -140, y: 50)
            Circle().fill(Color(hex: 0xF7F2CF).opacity(0.65)).frame(width: 170).blur(radius: 50).offset(x: 10, y: -80)
        }
    }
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

// A row of ticks with the current level picked out, like a dial.
struct Ruler: View {
    let level: Int  // 0-100

    var body: some View {
        Canvas { context, size in
            let ticks = 41
            let step = size.width / CGFloat(ticks - 1)
            let marked = Int((Double(max(0, min(100, level))) / 100 * Double(ticks - 1)).rounded())
            for i in 0..<ticks {
                let x = CGFloat(i) * step
                let tall = i % 5 == 0
                let height = i == marked ? size.height : (tall ? size.height * 0.6 : size.height * 0.38)
                let rect = CGRect(x: x - (i == marked ? 1.25 : 0.5), y: size.height - height,
                                  width: i == marked ? 2.5 : 1, height: height)
                context.fill(Path(roundedRect: rect, cornerRadius: 1),
                             with: .color(.white.opacity(i == marked ? 1 : (i <= marked ? 0.55 : 0.28))))
            }
        }
    }
}

extension Color {
    init(hex: UInt32) {
        self.init(red: Double((hex >> 16) & 0xFF) / 255, green: Double((hex >> 8) & 0xFF) / 255,
                  blue: Double(hex & 0xFF) / 255)
    }
}
