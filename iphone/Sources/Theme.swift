import SwiftUI
import UIKit

// The look: a quiet instrument. Near-black graphite (warm porcelain in Light mode), flat surfaces with
// hairline edges, big thin numerals, small spaced-out capitals for labels, thin line icons, and one
// colour, a warm orange, kept for what's live: the dial's level, a light that's on, the touch under
// your finger. It follows the iPhone's Light/Dark setting.
enum Theme {
    static let accent = Color(hex: 0xFF7A30)
    static let live = Color(hex: 0x4CD964)        // the "On" dot
    static let neon = accent                      // (app tint)
    static let radius: CGFloat = 30               // every card

    static func page(_ s: ColorScheme) -> Color { s == .dark ? Color(hex: 0x0B0B0C) : Color(hex: 0xF2F2EF) }
    static func surface(_ s: ColorScheme) -> Color { s == .dark ? Color(hex: 0x151517) : .white }
    static func raised(_ s: ColorScheme) -> Color { s == .dark ? Color(hex: 0x1D1D20) : Color(hex: 0xF6F6F4) }
    static func hairline(_ s: ColorScheme) -> Color { s == .dark ? .white.opacity(0.07) : .black.opacity(0.06) }
    static func ink(_ s: ColorScheme) -> Color { s == .dark ? Color(hex: 0xF4F4F2) : Color(hex: 0x161618) }
    static func soft(_ s: ColorScheme) -> Color { s == .dark ? .white.opacity(0.52) : .black.opacity(0.48) }
    static func faint(_ s: ColorScheme) -> Color { s == .dark ? .white.opacity(0.2) : .black.opacity(0.16) }
    static func pill(_ s: ColorScheme) -> Color { raised(s) }
}

// The page: flat graphite with a little light from the top, or flat porcelain.
struct Backdrop: View {
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        ZStack {
            Theme.page(scheme)
            if scheme == .dark {
                RadialGradient(colors: [Color(hex: 0x18181B), Color(hex: 0x0B0B0C).opacity(0)],
                               center: .top, startRadius: 0, endRadius: 560)
            }
        }
        .ignoresSafeArea()
    }
}

// A card: a flat surface with a hairline edge (and, in Light mode, a soft shadow under it).
struct Card: ViewModifier {
    @Environment(\.colorScheme) private var scheme
    var radius: CGFloat
    var fill: Color?

    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        content
            .background(
                shape.fill(fill ?? Theme.surface(scheme))
                    .shadow(color: .black.opacity(scheme == .dark ? 0 : 0.04), radius: 1, y: 1)
                    .shadow(color: .black.opacity(scheme == .dark ? 0 : 0.05), radius: 15, y: 12)
            )
            .overlay(shape.strokeBorder(Theme.hairline(scheme), lineWidth: 0.5))
    }
}

// A smaller raised piece inside a card: chips, the − and + buttons, the playback bar.
struct Raised: ViewModifier {
    @Environment(\.colorScheme) private var scheme
    var radius: CGFloat

    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        content
            .background(shape.fill(Theme.raised(scheme)))
            .overlay(shape.strokeBorder(Theme.hairline(scheme), lineWidth: 0.5))
    }
}

extension View {
    func card(_ radius: CGFloat = Theme.radius, fill: Color? = nil) -> some View {
        modifier(Card(radius: radius, fill: fill))
    }

    func raised(_ radius: CGFloat) -> some View { modifier(Raised(radius: radius)) }

    func surface(_ radius: CGFloat) -> some View { card(radius) }
}

// A label in small spaced-out capitals: LIVING ROOM, VOLUME.
struct Caption: View {
    let text: String
    @Environment(\.colorScheme) private var scheme
    init(_ text: String) { self.text = text }

    var body: some View {
        Text(text.uppercased())
            .font(.system(size: 11, weight: .medium))
            .tracking(1.4)
            .foregroundStyle(Theme.soft(scheme))
    }
}

// A chip: a short word in a small raised capsule (On, Off, Warm white).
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
            HStack(spacing: 8) {
                if let swatch {
                    Circle().fill(swatch).frame(width: 14, height: 14)
                        .overlay(Circle().strokeBorder(Theme.hairline(scheme), lineWidth: 0.5))
                }
                Text(title)
                    .font(.system(size: 13))
                    .foregroundStyle(selected ? Theme.ink(scheme) : Theme.soft(scheme))
            }
            .padding(.horizontal, 14)
            .frame(height: 32)
            .raised(16)
            .overlay(Capsule().strokeBorder(Theme.accent.opacity(selected ? 0.9 : 0), lineWidth: 1))
        }
        .buttonStyle(Pressable())
    }
}

extension Color {
    init(hex: UInt32) {
        self.init(red: Double((hex >> 16) & 0xFF) / 255, green: Double((hex >> 8) & 0xFF) / 255,
                  blue: Double(hex & 0xFF) / 255)
    }
}
