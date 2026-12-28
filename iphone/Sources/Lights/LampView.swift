import SwiftUI
import UIKit

// One lamp, all by hand: on or off, its own brightness, any colour on a wheel (round for the shade,
// out from the middle for how strong), whites from candle to daylight, quick colours, and its name,
// blink, what it follows on the TV, colour calibration and forget.
@MainActor
struct LampView: View {
    let lightID: String
    @ObservedObject var bus: LightBus
    var calibrate: (Light) -> Void = { _ in }
    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var scheme
    @State private var level = 80
    @State private var hue = 28.0
    @State private var saturation = 0.8
    @State private var kelvin = 2700
    @State private var usingWhite = true
    @State private var name = ""
    @State private var settle: Task<Void, Never>?
    @State private var lastLive = Date.distantPast
    @State private var loaded = false
    @State private var newRoom = false
    @State private var roomName = ""

    private var light: Light? { bus.lights.first { $0.id == lightID } }

    private static let quick: [(String, LightBus.Shade)] = [
        ("Candle", .white(2200)), ("Warm", .white(2700)), ("Neutral", .white(4000)), ("Daylight", .white(6500)),
        ("Red", .colour(0, 1)), ("Orange", .colour(28, 1)), ("Yellow", .colour(52, 1)), ("Green", .colour(125, 1)),
        ("Cyan", .colour(185, 1)), ("Blue", .colour(225, 1)), ("Purple", .colour(275, 1)), ("Pink", .colour(320, 0.75)),
    ]

    var body: some View {
        ZStack {
            DotPage()
            if let light {
                ScrollView {
                    VStack(spacing: 14) {
                        header(light)
                        preview(light)
                        brightnessCard(light)
                        wheelCard
                        whiteCard
                        quickCard
                        moreCard(light)
                    }
                    .padding(.horizontal, 20)
                    .padding(.top, 18)
                    .padding(.bottom, 30)
                }
                .scrollIndicators(.hidden)
            } else {
                Caption("This light was removed.")
            }
        }
        .onAppear(perform: load)
    }

    private func load() {
        guard !loaded, let light else { return }
        loaded = true
        name = light.name
        level = light.level ?? 80
        switch bus.shade(of: light) {
        case .white(let k): kelvin = k; usingWhite = true
        case .colour(let h, let s): hue = h; saturation = s; usingWhite = false
        }
    }

    // MARK: Pieces

    private func header(_ light: Light) -> some View {
        HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 4) {
                TextField("Name", text: $name)
                    .font(.system(size: 30, weight: .light))
                    .foregroundStyle(Look.ink(scheme))
                    .submitLabel(.done)
                    .onSubmit { bus.rename(light, name) }
                Text("\(light.brand) · \(light.ip)").font(.system(size: 13)).foregroundStyle(Look.mute(scheme))
            }
            Spacer()
            SoftCircle(symbol: "power", size: 52, selected: light.on) {
                bus.setPower(light, !light.on)
            }
            .accessibilityLabel(light.on ? "Turn off" : "Turn on")
            SoftCircle(symbol: "xmark", size: 44) {
                if name != light.name { bus.rename(light, name) }
                dismiss()
            }
            .accessibilityLabel("Close")
        }
    }

    // A glowing swatch of what the lamp shows now.
    private func preview(_ light: Light) -> some View {
        let colour = swatch
        return RoundedRectangle(cornerRadius: 30, style: .continuous)
            .fill(RadialGradient(colors: light.on ? [colour, colour.opacity(0.35), Look.page(scheme).opacity(0)]
                                                  : [Look.mute(scheme).opacity(0.15), .clear],
                                 center: .center, startRadius: 4, endRadius: 170))
            .frame(height: 120)
            .overlay(alignment: .bottomLeading) {
                Text(light.on ? "\(describe) · \(level)%" : "Off")
                    .font(.system(size: 15, weight: .medium))
                    .foregroundStyle(Look.ink(scheme))
                    .padding(18)
            }
            .soft(30)
            .animation(.snappy, value: light.on)
    }

    private func brightnessCard(_ light: Light) -> some View {
        VStack(spacing: 4) {
            HStack {
                Text("Brightness").foregroundStyle(Look.ink(scheme))
                Spacer()
                Text("\(level)%").foregroundStyle(Look.ink(scheme)).monospacedDigit().contentTransition(.numericText())
            }
            .font(.system(size: 15))
            DotMeter(value: $level, range: 1...100, dot: 3.2, gap: 5, color: Look.ink(scheme)) {}
                .onChange(of: level) { _, _ in push() }
        }
        .padding(.horizontal, 22)
        .padding(.top, 16)
        .padding(.bottom, 6)
        .soft(30)
    }

    private var wheelCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("Colour").font(.system(size: 15)).foregroundStyle(Look.ink(scheme))
                Spacer()
                if !usingWhite {
                    Text("\(Int(saturation * 100))% strong").font(.system(size: 13)).foregroundStyle(Look.mute(scheme))
                }
            }
            ColourWheel(hue: $hue, saturation: $saturation, active: !usingWhite) {
                usingWhite = false
                push()
            }
            .frame(maxWidth: 300)
            .frame(maxWidth: .infinity)
        }
        .padding(20)
        .soft(30)
    }

    private var whiteCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("White").font(.system(size: 15)).foregroundStyle(Look.ink(scheme))
                Spacer()
                Text("\(kelvin) K").font(.system(size: 13)).foregroundStyle(Look.mute(scheme)).monospacedDigit()
            }
            WhiteBar(kelvin: $kelvin, active: usingWhite) {
                usingWhite = true
                push()
            }
            HStack {
                Text("Candle").font(.system(size: 11))
                Spacer()
                Text("Daylight").font(.system(size: 11))
            }
            .foregroundStyle(Look.mute(scheme))
        }
        .padding(20)
        .soft(30)
    }

    private var quickCard: some View {
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: 4), spacing: 12) {
            ForEach(Self.quick, id: \.0) { title, shade in
                Button {
                    haptic()
                    apply(shade)
                } label: {
                    VStack(spacing: 6) {
                        Circle()
                            .fill(colour(of: shade))
                            .frame(width: 40, height: 40)
                            .overlay(Circle().stroke(Look.ink(scheme).opacity(isCurrent(shade) ? 0.9 : 0.08),
                                                     lineWidth: isCurrent(shade) ? 2.5 : 1))
                        Text(title).font(.system(size: 11)).foregroundStyle(Look.mute(scheme))
                    }
                }
                .buttonStyle(Pressable())
                .accessibilityLabel(title)
            }
        }
        .padding(18)
        .soft(30)
    }

    private func moreCard(_ light: Light) -> some View {
        VStack(spacing: 0) {
            row("light.beacon.max", "Blink, to find it") { bus.blink(light) }
            Divider().padding(.leading, 52)
            HStack {
                Image(systemName: "square.split.2x2").frame(width: 30)
                Text("Room")
                Spacer()
                Menu {
                    Button("No room") { bus.setRoom(light, nil) }
                    ForEach(bus.rooms, id: \.self) { room in Button(room) { bus.setRoom(light, room) } }
                    Divider()
                    Button("New room…", systemImage: "plus") { newRoom = true }
                } label: {
                    Text(light.room ?? "None").foregroundStyle(Look.mute(scheme))
                }
            }
            .font(.system(size: 15))
            .foregroundStyle(Look.ink(scheme))
            .padding(.horizontal, 16)
            .frame(height: 54)
            .alert("New room", isPresented: $newRoom) {
                TextField("e.g. Living room", text: $roomName)
                Button("Cancel", role: .cancel) { roomName = "" }
                Button("Add") { bus.setRoom(light, roomName); roomName = "" }
            }
            Divider().padding(.leading, 52)
            HStack {
                Image(systemName: "tv").frame(width: 30)
                Text("During Follow the TV")
                Spacer()
                Picker("", selection: Binding(
                    get: { light.follows?.rawValue ?? "auto" },
                    set: { bus.setFollow(light, Follow(rawValue: $0)) })) {
                    Text("Automatic").tag("auto")
                    ForEach(Follow.allCases) { follow in Text(follow.title).tag(follow.rawValue) }
                }
                .labelsHidden()
                .tint(Look.mute(scheme))
            }
            .font(.system(size: 15))
            .foregroundStyle(Look.ink(scheme))
            .padding(.horizontal, 16)
            .frame(height: 54)
            Divider().padding(.leading, 52)
            row("camera.aperture", light.colourFix == nil ? "Calibrate colours" : "Calibrate colours again") {
                dismiss()
                calibrate(light)
            }
            Divider().padding(.leading, 52)
            row("trash", "Forget this light", destructive: true) {
                bus.forget(light)
                dismiss()
            }
        }
        .soft(26)
    }

    private func row(_ symbol: String, _ title: String, destructive: Bool = false, action: @escaping () -> Void) -> some View {
        Button {
            haptic()
            action()
        } label: {
            HStack {
                Image(systemName: symbol).frame(width: 30)
                Text(title)
                Spacer()
            }
            .font(.system(size: 15))
            .foregroundStyle(destructive ? Color.red.opacity(0.8) : Look.ink(scheme))
            .padding(.horizontal, 16)
            .frame(height: 54)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    // MARK: Colour

    private var shade: LightBus.Shade { usingWhite ? .white(kelvin) : .colour(hue, saturation) }
    private var swatch: Color { colour(of: shade) }

    private func colour(of shade: LightBus.Shade) -> Color {
        switch shade {
        case .white(let k): return WhiteBar.colour(k)
        case .colour(let h, let s): return Color(hue: h / 360, saturation: s, brightness: 1)
        }
    }

    private func isCurrent(_ preset: LightBus.Shade) -> Bool {
        switch (preset, shade) {
        case (.white(let a), .white(let b)): return abs(a - b) < 150
        case (.colour(let h1, let s1), .colour(let h2, let s2)):
            let dh = abs(h1 - h2).truncatingRemainder(dividingBy: 360)
            return min(dh, 360 - dh) < 8 && abs(s1 - s2) < 0.08
        default: return false
        }
    }

    private var describe: String {
        switch shade {
        case .white(let k): return k < 2500 ? "Candle" : k < 3300 ? "Warm white" : k < 5000 ? "Neutral white" : "Daylight"
        case .colour(let h, let s):
            let base: String
            switch h {
            case ..<14, 345...: base = "Red"
            case ..<40: base = "Orange"
            case ..<65: base = "Yellow"
            case ..<160: base = "Green"
            case ..<200: base = "Cyan"
            case ..<250: base = "Blue"
            case ..<295: base = "Purple"
            default: base = "Pink"
            }
            return s < 0.45 ? "Pale " + base.lowercased() : base
        }
    }

    private func apply(_ preset: LightBus.Shade) {
        switch preset {
        case .white(let k): kelvin = k; usingWhite = true
        case .colour(let h, let s): hue = h; saturation = s; usingWhite = false
        }
        push()
    }

    // Sends while dragging (at most 15 times a second), then once more when you stop, which is saved.
    private func push() {
        guard let light else { return }
        if Date().timeIntervalSince(lastLive) > 1.0 / 15 {
            lastLive = Date()
            bus.setLamp(light, level: level, shade: shade, live: true)
        }
        settle?.cancel()
        settle = Task { @MainActor in
            try? await Task.sleep(nanoseconds: 220_000_000)
            guard !Task.isCancelled, let light = self.light else { return }
            bus.setLamp(light, level: level, shade: shade)
        }
    }
}

// A colour wheel: round for the shade, from the middle (white) out to the edge (strongest).
struct ColourWheel: View {
    @Binding var hue: Double
    @Binding var saturation: Double
    var active = true
    var changed: () -> Void

    var body: some View {
        GeometryReader { geo in
            let size = min(geo.size.width, geo.size.height)
            let radius = size / 2
            let angle = hue * .pi / 180
            let knob = CGPoint(x: radius + cos(angle) * saturation * radius, y: radius + sin(angle) * saturation * radius)
            ZStack {
                Circle().fill(AngularGradient(colors: stride(from: 0.0, through: 360.0, by: 20).map {
                    Color(hue: $0 / 360, saturation: 1, brightness: 1)
                }, center: .center))
                Circle().fill(RadialGradient(colors: [.white, .white.opacity(0)], center: .center,
                                             startRadius: 0, endRadius: radius))
                if active {
                    Circle()
                        .fill(Color(hue: hue / 360, saturation: saturation, brightness: 1))
                        .frame(width: 30, height: 30)
                        .overlay(Circle().stroke(.white, lineWidth: 3))
                        .shadow(color: .black.opacity(0.3), radius: 4, y: 1)
                        .position(knob)
                }
            }
            .frame(width: size, height: size)
            .contentShape(Circle())
            .gesture(DragGesture(minimumDistance: 0).onChanged { drag in
                let dx = drag.location.x - radius, dy = drag.location.y - radius
                var degrees = atan2(dy, dx) * 180 / .pi
                if degrees < 0 { degrees += 360 }
                hue = degrees
                saturation = min(1, max(0, hypot(dx, dy) / radius))
                changed()
            })
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .aspectRatio(1, contentMode: .fit)
        .accessibilityElement()
        .accessibilityLabel("Colour wheel")
        .accessibilityValue("Hue \(Int(hue)) degrees, \(Int(saturation * 100))% strong")
        .accessibilityAdjustableAction { direction in
            hue = (hue + (direction == .increment ? 15 : 345)).truncatingRemainder(dividingBy: 360)
            changed()
        }
    }
}

// Whites from candle (2200 K) to daylight (6500 K). Drag or tap along it.
struct WhiteBar: View {
    @Binding var kelvin: Int
    var active = true
    var changed: () -> Void
    static let range = 2200...6500

    static func colour(_ k: Int) -> Color {
        let t = Double(k - range.lowerBound) / Double(range.upperBound - range.lowerBound)
        // Amber at the warm end to a cool bluish white.
        return Color(red: 1 - 0.1 * t, green: 0.72 + 0.22 * t, blue: 0.42 + 0.58 * t)
    }

    var body: some View {
        GeometryReader { geo in
            let t = Double(kelvin - Self.range.lowerBound) / Double(Self.range.upperBound - Self.range.lowerBound)
            ZStack(alignment: .leading) {
                Capsule().fill(LinearGradient(colors: [2200, 3000, 4000, 5200, 6500].map { Self.colour($0) },
                                              startPoint: .leading, endPoint: .trailing))
                    .frame(height: 22)
                if active {
                    Circle()
                        .fill(Self.colour(kelvin))
                        .frame(width: 32, height: 32)
                        .overlay(Circle().stroke(.white, lineWidth: 3))
                        .shadow(color: .black.opacity(0.25), radius: 4, y: 1)
                        .offset(x: max(0, min(geo.size.width - 32, t * geo.size.width - 16)))
                }
            }
            .frame(height: 34)
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 0).onChanged { drag in
                let f = min(1, max(0, drag.location.x / geo.size.width))
                let k = Double(Self.range.lowerBound) + f * Double(Self.range.upperBound - Self.range.lowerBound)
                kelvin = Int((k / 50).rounded() * 50)
                changed()
            })
        }
        .frame(height: 34)
        .accessibilityElement()
        .accessibilityLabel("White")
        .accessibilityValue("\(kelvin) kelvin")
        .accessibilityAdjustableAction { direction in
            kelvin = min(Self.range.upperBound, max(Self.range.lowerBound, kelvin + (direction == .increment ? 300 : -300)))
            changed()
        }
    }
}
