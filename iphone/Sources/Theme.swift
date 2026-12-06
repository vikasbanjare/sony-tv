import SwiftUI

// The look: soft grey with big white cards in light mode, deep-green frosted glass in dark mode,
// a glowing green → lime → orange gradient for the volume card, numbers drawn in LED-style dots,
// and a neon green accent. It follows the iPhone's Light/Dark setting.
enum Theme {
    static let neon = Color(hex: 0x34E065)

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

// The page behind everything: soft light grey with faint green and peach glows, or near-black with
// deep green ones.
struct Backdrop: View {
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        ZStack {
            if scheme == .dark {
                Color(hex: 0x050806)
                Circle().fill(Color(hex: 0x1E5A2C)).frame(width: 520).blur(radius: 120).offset(x: -150, y: -280)
                Circle().fill(Color(hex: 0x0F3A1C)).frame(width: 480).blur(radius: 120).offset(x: 170, y: 240)
                Circle().fill(Color(hex: 0x5D6E16).opacity(0.45)).frame(width: 300).blur(radius: 110).offset(x: 130, y: -60)
            } else {
                LinearGradient(colors: [Color(hex: 0xF5F5F3), Color(hex: 0xE6E6E3)], startPoint: .top, endPoint: .bottom)
                Circle().fill(Color(hex: 0xCDF3C4).opacity(0.6)).frame(width: 420).blur(radius: 110).offset(x: -160, y: -320)
                Circle().fill(Color(hex: 0xFFD9B3).opacity(0.5)).frame(width: 380).blur(radius: 110).offset(x: 170, y: 330)
            }
        }
        .ignoresSafeArea()
    }
}

// A card: white and softly shadowed in light mode, frosted glass in dark mode.
struct Surface: ViewModifier {
    @Environment(\.colorScheme) private var scheme
    var radius: CGFloat

    func body(content: Content) -> some View {
        content
            .background {
                RoundedRectangle(cornerRadius: radius, style: .continuous)
                    .fill(scheme == .dark ? AnyShapeStyle(.ultraThinMaterial) : AnyShapeStyle(Color.white.opacity(0.82)))
            }
            .overlay(RoundedRectangle(cornerRadius: radius, style: .continuous)
                .strokeBorder(scheme == .dark ? Color.white.opacity(0.10) : Color.white, lineWidth: 1))
            .shadow(color: .black.opacity(scheme == .dark ? 0.35 : 0.07), radius: 18, y: 8)
    }
}

extension View {
    func surface(_ radius: CGFloat) -> some View { modifier(Surface(radius: radius)) }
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
