import SwiftUI
import UIKit

// Your lights, in the soft look: a dotted pale page, a teal Sync with TV pill, a soft card of feathered
// tiles (green and pink when on, grey when off; tap to switch, hold for more), then Brightness and Colour.
@MainActor
struct LightsView: View {
    @StateObject private var bus = LightBus()
    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var scheme
    @State private var brightness = 80        // percent, 10-100
    @State private var hue = 28.0             // degrees
    @State private var white: Int?            // a white (kelvin) instead of a colour
    @State private var syncing = false
    @State private var showColour = false
    @State private var showHelp = false
    @State private var settleSend: Task<Void, Never>?

    var body: some View {
        ZStack {
            DotPage()
            ScrollView {
                VStack(spacing: 16) {
                    topRow
                    syncPill
                    lightsCard
                    if !bus.lights.isEmpty {
                        brightnessRow
                        colourRow
                    }
                    if let message = bus.message {
                        Caption(message).frame(maxWidth: .infinity, alignment: .leading)
                    }
                    if showHelp || bus.lights.isEmpty {
                        Text("Philips WiZ: in the WiZ app, Settings → Security → turn on \"Allow local communication\". "
                             + "Yeelight lamps: in the Yeelight app, open the lamp → Settings → turn on \"LAN Control\". "
                             + "Lights only work on the same Wi-Fi as this iPhone.")
                            .font(.system(size: 12))
                            .foregroundStyle(Theme.softGrey(scheme))
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(.horizontal, 6)
                    }
                }
                .padding(.horizontal, 18)
                .padding(.top, 24)
                .padding(.bottom, 40)
            }
            .scrollIndicators(.hidden)
        }
        .onChange(of: brightness) { _, _ in sendPick() }
        .onChange(of: hue) { _, _ in sendPick() }
        .onChange(of: white) { _, _ in sendPick() }
        .task { if bus.lights.isEmpty { await bus.scan() } }
        .fullScreenCover(isPresented: $syncing) { SyncView(bus: bus) }
    }

    // MARK: Pieces

    // Back on the left; scan again and how to add lights on the right.
    private var topRow: some View {
        HStack(spacing: 12) {
            SoftCircle(symbol: "chevron.left") { dismiss() }
            Spacer()
            SoftCircle(symbol: "arrow.triangle.2.circlepath") { Task { await bus.scan() } }
                .disabled(bus.scanning)
                .opacity(bus.scanning ? 0.5 : 1)
            SoftCircle(symbol: "plus") { withAnimation(.snappy) { showHelp.toggle() } }
        }
    }

    // Teal pill: start the TV sync.
    private var syncPill: some View {
        Button {
            haptic(.medium)
            syncing = true
        } label: {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Sync with TV").font(.system(size: 19)).tracking(-0.4)
                    Text("Lights follow the screen").font(.system(size: 13)).opacity(0.85)
                }
                Spacer()
                Text("Start")
                    .font(.system(size: 15))
                    .padding(.horizontal, 20)
                    .frame(height: 42)
                    .background(Capsule().fill(.white.opacity(0.28)))
                    .overlay(Capsule().strokeBorder(.white.opacity(0.5), lineWidth: 0.8))
            }
            .foregroundStyle(.white)
            .padding(.leading, 24)
            .padding(.trailing, 16)
            .frame(height: 84)
            .background(Capsule().fill(RadialGradient(colors: [Color(hex: 0x3F9671), Color(hex: 0x7DB89C), Color(hex: 0xCFE4D9)],
                                                      center: UnitPoint(x: 0.3, y: 0.55), startRadius: 0, endRadius: 260)))
            .overlay(Capsule().strokeBorder(.white.opacity(0.7), lineWidth: 6).blur(radius: 6).clipShape(Capsule()))
            .shadow(color: Color(hex: 0x3F9671).opacity(0.25), radius: 16, y: 10)
            .opacity(bus.lights.isEmpty ? 0.5 : 1)
        }
        .buttonStyle(Pressable())
        .disabled(bus.lights.isEmpty)
    }

    // "Lights / 3 of 4 on", a dash for all off (or all on), then a 2-column grid of tiles.
    private var lightsCard: some View {
        let onCount = bus.lights.filter(\.on).count
        return VStack(alignment: .leading, spacing: 16) {
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Lights").font(.system(size: 22)).tracking(-0.6).foregroundStyle(Theme.softText(scheme))
                    Text(bus.lights.isEmpty ? (bus.scanning ? "Looking on your Wi-Fi…" : "None found yet")
                                            : "\(onCount) of \(bus.lights.count) on")
                        .font(.system(size: 13))
                        .foregroundStyle(Theme.softGrey(scheme))
                }
                Spacer()
                if !bus.lights.isEmpty {
                    SoftCircle(symbol: onCount > 0 ? "minus" : "plus", size: 44) { bus.setAllPower(onCount == 0) }
                        .accessibilityLabel(onCount > 0 ? "All off" : "All on")
                }
            }
            .padding(.horizontal, 6)
            LazyVGrid(columns: [GridItem(.flexible(), spacing: 12), GridItem(.flexible(), spacing: 12)], spacing: 12) {
                ForEach(Array(bus.lights.enumerated()), id: \.element.id) { index, light in
                    tile(light, pink: index % 2 == 1)
                }
            }
        }
        .padding(14)
        .padding(.top, 6)
        .soft(44)
    }

    // On: a feathered green or pink tile with the brightness; off: a plain soft tile.
    private func tile(_ light: Light, pink: Bool) -> some View {
        Button {
            haptic(.medium)
            bus.setPower(light, !light.on)
        } label: {
            VStack(alignment: .leading) {
                Text(light.on ? "\(brightness)" : "Off")
                    .font(.system(size: light.on ? 44 : 26, weight: .thin))
                    .tracking(-1.5)
                    .monospacedDigit()
                Spacer(minLength: 6)
                HStack(alignment: .bottom) {
                    Text(light.name)
                        .font(.system(size: 14))
                        .lineLimit(2)
                        .multilineTextAlignment(.leading)
                    Spacer(minLength: 4)
                    Image(systemName: "power").font(.system(size: 14, weight: .medium))
                }
            }
            .foregroundStyle(light.on ? Color(hex: 0x23302A) : Theme.softGrey(scheme))
            .padding(16)
            .frame(maxWidth: .infinity, minHeight: 150, alignment: .leading)
            .background {
                if light.on {
                    Feather(centre: pink ? Theme.pink : Color(hex: 0x38963A),
                            edge: pink ? Color(hex: 0xFDEBF1) : Color(hex: 0xEEF5E4))
                } else {
                    RoundedRectangle(cornerRadius: 40, style: .continuous).fill(.clear).soft(40)
                }
            }
            .contentShape(RoundedRectangle(cornerRadius: 40, style: .continuous))
        }
        .buttonStyle(Pressable())
        .contextMenu {
            Picker("During Sync with TV", selection: Binding(
                get: { light.follows?.rawValue ?? "auto" },
                set: { bus.setFollow(light, Follow(rawValue: $0)) })) {
                Text("Automatic (\(bus.follow(of: light).title))").tag("auto")
                ForEach(Follow.allCases) { follow in Text(follow.title).tag(follow.rawValue) }
            }
            Button { bus.blink(light) } label: { Label("Blink", systemImage: "light.beacon.max") }
            Button(role: .destructive) { bus.forget(light) } label: { Label("Forget", systemImage: "trash") }
        }
    }

    // "Brightness 80%" with − and + (hold to keep going).
    private var brightnessRow: some View {
        HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
                Text("Brightness").font(.system(size: 16)).foregroundStyle(Theme.softText(scheme))
                Text("\(brightness)%").font(.system(size: 13)).foregroundStyle(Theme.softGrey(scheme)).monospacedDigit()
            }
            Spacer()
            RepeatButton(symbol: "minus", width: 44, height: 44) { brightness = max(10, brightness - 5) }
                .soft(22, fill: scheme == .dark ? Theme.softFill(scheme) : Color(hex: 0xECECEC))
            RepeatButton(symbol: "plus", width: 44, height: 44) { brightness = min(100, brightness + 5) }
                .soft(22, fill: scheme == .dark ? Theme.softFill(scheme) : Color(hex: 0xECECEC))
        }
        .padding(.leading, 22)
        .padding(.trailing, 12)
        .frame(height: 72)
        .soft(36)
    }

    // "Colour / Warm white"; + opens the spectrum and the two whites.
    private var colourRow: some View {
        VStack(spacing: 0) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Colour").font(.system(size: 16)).foregroundStyle(Theme.softText(scheme))
                    Text(colourName).font(.system(size: 13)).foregroundStyle(Theme.softGrey(scheme))
                }
                Spacer()
                SoftCircle(symbol: showColour ? "minus" : "plus", size: 44) { withAnimation(.snappy) { showColour.toggle() } }
            }
            .padding(.leading, 22)
            .padding(.trailing, 12)
            .frame(height: 72)
            if showColour {
                VStack(spacing: 16) {
                    HueBar(hue: $hue, active: white == nil) { white = nil }
                        .padding(.horizontal, 4)
                    HStack(spacing: 8) {
                        Chip(title: "Warm white", swatch: Color(hex: 0xFFE2B8), selected: white == 2700) { white = 2700 }
                        Chip(title: "Daylight", swatch: Color(hex: 0xEEF3FF), selected: white == 5000) { white = 5000 }
                        Spacer()
                    }
                }
                .padding(.horizontal, 18)
                .padding(.bottom, 18)
            }
        }
        .soft(36)
    }

    // MARK: Colour

    private var colourName: String {
        if let white { return white < 4000 ? "Warm white" : "Daylight" }
        switch hue {
        case ..<14, 345...: return "Red"
        case ..<40: return "Orange"
        case ..<65: return "Yellow"
        case ..<160: return "Green"
        case ..<200: return "Cyan"
        case ..<250: return "Blue"
        case ..<295: return "Purple"
        default: return "Pink"
        }
    }

    // Sends the colour now (at most 12 times a second while dragging), then once more when you stop,
    // so the last value always arrives.
    private func sendPick() {
        var r: CGFloat = 1, g: CGFloat = 1, b: CGFloat = 1, a: CGFloat = 1
        if let white {
            if white < 4000 { r = 1; g = 0.78; b = 0.5 }
        } else {
            _ = UIColor(hue: hue / 360, saturation: 1, brightness: 1, alpha: 1).getRed(&r, green: &g, blue: &b, alpha: &a)
        }
        let level = Double(brightness) / 100
        let temp = white ?? 5000
        let plain = white != nil
        bus.setColor(r: Double(r), g: Double(g), b: Double(b), brightness: level, live: true, white: plain, temp: temp)
        settleSend?.cancel()
        settleSend = Task { @MainActor in
            try? await Task.sleep(nanoseconds: 250_000_000)
            guard !Task.isCancelled else { return }
            bus.setColor(r: Double(r), g: Double(g), b: Double(b), brightness: level, white: plain, temp: temp)
        }
    }
}

// A thin spectrum with a round handle in the colour it's on. Drag or tap anywhere along it.
@MainActor
struct HueBar: View {
    @Binding var hue: Double
    var active = true
    var touched: () -> Void = {}
    @State private var dragging = false

    private static let spectrum: [Color] = stride(from: 0.0, through: 360.0, by: 30.0).map {
        Color(hue: $0 / 360, saturation: 0.8, brightness: 1)
    }

    var body: some View {
        GeometryReader { geo in
            let width = geo.size.width
            ZStack(alignment: .leading) {
                Capsule()
                    .fill(LinearGradient(colors: Self.spectrum, startPoint: .leading, endPoint: .trailing))
                    .frame(height: 8)
                    .opacity(active ? 1 : 0.5)
                Circle()
                    .fill(Color(hue: hue / 360, saturation: 0.8, brightness: 1))
                    .frame(width: 26, height: 26)
                    .overlay(Circle().strokeBorder(.white, lineWidth: 3))
                    .shadow(color: .black.opacity(0.3), radius: 4, y: 2)
                    .scaleEffect(dragging ? 1.15 : 1)
                    .opacity(active ? 1 : 0.6)
                    .offset(x: width * CGFloat(hue / 360) - 13)
            }
            .frame(height: 26)
            .frame(maxHeight: .infinity)
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { g in
                        if !dragging {
                            dragging = true
                            haptic()
                            touched()
                        }
                        hue = Double(min(359, max(0, g.location.x / max(1, width) * 360)))
                    }
                    .onEnded { _ in dragging = false }
            )
            .animation(.spring(response: 0.25, dampingFraction: 0.7), value: dragging)
        }
        .frame(height: 30)
    }
}

// While the lights follow the TV, in the soft look: the camera in a 3:4 card with the TV's outline (tap
// the TV if it's wrong), a feathered tile per light in the colour it's showing now, what's on screen,
// and a soft bar with the colour strength and Stop.
@MainActor
struct SyncView: View {
    @ObservedObject var bus: LightBus
    @StateObject private var sampler = ColorSampler()
    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var scheme
    @State private var strength = 60          // percent

    var body: some View {
        ZStack {
            DotPage()
            ScrollView {
                VStack(spacing: 14) {
                    header
                    HStack(alignment: .top, spacing: 14) {
                        camera.frame(width: 168, height: 224)
                        status
                    }
                    LazyVGrid(columns: [GridItem(.flexible(), spacing: 12), GridItem(.flexible(), spacing: 12)], spacing: 12) {
                        ForEach(bus.lights.filter(\.on)) { light in lightCard(light) }
                    }
                    if !sampler.shares.isEmpty { ColourShares(shares: sampler.shares) }
                }
                .padding(.horizontal, 18)
                .padding(.top, 20)
                .padding(.bottom, 20)
            }
            .scrollIndicators(.hidden)
            .safeAreaInset(edge: .bottom) { controls }
        }
        .onChange(of: strength) { _, value in sampler.intensity = Double(value) / 100 }
        .onChange(of: sampler.screen) { _, found in if found != nil { haptic(.medium) } }
        .onAppear {
            UIApplication.shared.isIdleTimerDisabled = true
            sampler.intensity = Double(strength) / 100
            sampler.onScene = { [weak bus] scene in bus?.apply(scene) }
            bus.startLive()
            sampler.start()
        }
        .onDisappear {
            UIApplication.shared.isIdleTimerDisabled = false
            sampler.onScene = nil
            sampler.stop()
            bus.stopLive()
        }
    }

    private var header: some View {
        HStack {
            VStack(alignment: .leading, spacing: 2) {
                Caption("Sync with TV")
                Text(sampler.looking ? "Finding your TV" : (sampler.lost ? "Reading the middle" : "Following"))
                    .font(.system(size: 30))
                    .tracking(-1.2)
                    .foregroundStyle(Theme.softText(scheme))
                    .contentTransition(.opacity)
            }
            Spacer()
            SoftCircle(symbol: "xmark", size: 48) { dismiss() }
        }
        .animation(.easeOut(duration: 0.3), value: sampler.looking)
    }

    // The camera, the same 3:4 as its pictures so nothing is cropped, with the TV's outline.
    private var camera: some View {
        GeometryReader { geo in
            let size = geo.size
            ZStack {
                if sampler.denied {
                    Text("Allow the camera in Settings → TV Remote")
                        .font(.system(size: 12))
                        .foregroundStyle(.white.opacity(0.7))
                        .multilineTextAlignment(.center)
                        .padding()
                } else {
                    CameraPreview(session: sampler.session)
                        .onTapGesture(coordinateSpace: .local) { location in
                            sampler.pick(at: CGPoint(x: location.x / size.width, y: location.y / size.height))
                        }
                    let outline = outlinePath(in: size)
                    Rectangle()
                        .fill(.black.opacity(sampler.screen == nil ? 0.2 : 0.5))
                        .reverseMask { outline.fill() }
                        .allowsHitTesting(false)
                    outline
                        .stroke(.white, style: StrokeStyle(lineWidth: 1.5, lineJoin: .round))
                        .shadow(color: .white.opacity(0.8), radius: 6)
                        .opacity(sampler.screen == nil ? 0 : 1)
                        .allowsHitTesting(false)
                }
            }
            .frame(width: size.width, height: size.height)
            .clipShape(RoundedRectangle(cornerRadius: 30, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 30, style: .continuous).strokeBorder(Theme.rim, lineWidth: 1).opacity(0.5))
            .animation(.easeOut(duration: 0.4), value: sampler.screen)
        }
    }

    // What's happening: a tag, a line about it, and Find TV again.
    private var status: some View {
        VStack(alignment: .leading, spacing: 10) {
            Tag(text: sampler.looking ? "Looking" : (sampler.calibrated ? "Colour-matched" : "Estimated"),
                lit: !sampler.looking && sampler.calibrated)
            Text(tip)
                .font(.system(size: 14))
                .foregroundStyle(Theme.softText(scheme))
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
            Toggle("Auto track", isOn: $sampler.autoTrack)
                .font(.system(size: 14))
                .foregroundStyle(Theme.softText(scheme))
                .tint(Theme.green)
            Chip(title: sampler.looking ? "Finding…" : "Find TV again") { sampler.findAgain() }
                .disabled(sampler.looking)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        .padding(.vertical, 6)
    }

    private var tip: String {
        if let hint = sampler.hint { return hint + "." }
        if sampler.looking { return "Your TV flashes for two seconds so the camera can match it. Keep the iPhone still." }
        if sampler.lost { return "Tap the TV in the picture." }
        let follow = sampler.autoTrack ? " Following it as the iPhone moves." : ""
        return (sampler.calibrated ? "Locked to your TV's screen and colours." : "Found the TV.") + follow + " Wrong place? Tap the TV."
    }

    // One light: a feathered tile in the colour it's showing, with its brightness.
    private func lightCard(_ light: Light) -> some View {
        let reading = sampler.scene[bus.follow(of: light)] ?? sampler.scene[.whole]
        let colour = reading.map { Color(red: $0.white ? 1 : $0.r, green: $0.white ? 0.82 : $0.g, blue: $0.white ? 0.6 : $0.b) }
            ?? Theme.softGrey(scheme)
        return VStack(alignment: .leading) {
            Text(String(Int(((reading?.brightness ?? 0) * 100).rounded())))
                .font(.system(size: 40, weight: .thin))
                .tracking(-1.5)
                .monospacedDigit()
            Spacer(minLength: 6)
            Text(light.name).font(.system(size: 14)).lineLimit(1)
            Text(bus.follow(of: light).title).font(.system(size: 11)).opacity(0.7)
        }
        .foregroundStyle(Color(hex: 0x23302A))
        .padding(16)
        .frame(maxWidth: .infinity, minHeight: 140, alignment: .leading)
        .background(Feather(centre: colour, edge: Color(hex: 0xF4F4F2), radius: 36))
        .animation(.easeOut(duration: 0.2), value: reading?.r)
    }

    // The glass bar: colour strength on a ruler, and Stop.
    private var controls: some View {
        VStack(spacing: 12) {
            HStack {
                Caption("Colour strength")
                Spacer()
                Text("\(strength)%").font(.system(size: 13).monospacedDigit()).foregroundStyle(Theme.softText(scheme))
            }
            Ruler(value: Double(strength) / 100, steps: 100, color: Theme.softText(scheme)) { strength = min(100, max(0, strength + $0 * 2)) }
            Button {
                haptic(.medium)
                dismiss()
            } label: {
                Text("Stop")
                    .font(.system(size: 17))
                    .foregroundStyle(.white)
                    .frame(maxWidth: .infinity)
                    .frame(height: 54)
                    .background(Capsule().fill(Theme.softText(scheme)))
            }
            .buttonStyle(Pressable())
        }
        .padding(16)
        .soft(32)
        .padding(.horizontal, 12)
        .padding(.bottom, 4)
    }

    // The TV's outline in the camera card: its corners, 0-1 of the picture (the middle if not found).
    private func outlinePath(in size: CGSize) -> Path {
        let corners = sampler.screen ?? [CGPoint(x: 0.1, y: 0.3), CGPoint(x: 0.9, y: 0.3),
                                         CGPoint(x: 0.9, y: 0.6), CGPoint(x: 0.1, y: 0.6)]
        var path = Path()
        for (n, p) in corners.enumerated() {
            let point = CGPoint(x: p.x * size.width, y: p.y * size.height)
            if n == 0 { path.move(to: point) } else { path.addLine(to: point) }
        }
        path.closeSubpath()
        return path
    }
}

extension View {
    // Everything except where the mask is.
    func reverseMask<Mask: View>(@ViewBuilder _ mask: () -> Mask) -> some View {
        self.mask {
            Rectangle().overlay(alignment: .center) { mask().blendMode(.destinationOut) }.compositingGroup()
        }
    }
}

// How much of the screen each colour covers, as one bar with the names and percentages under it.
struct ColourShares: View {
    let shares: [Share]
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let total = max(0.0001, shares.reduce(0) { $0 + $1.fraction })
        VStack(alignment: .leading, spacing: 10) {
            Caption("Colours on screen")
            GeometryReader { geo in
                HStack(spacing: 2) {
                    ForEach(shares) { share in
                        Rectangle().fill(share.color).frame(width: max(2, geo.size.width * share.fraction / total - 2))
                    }
                }
                .clipShape(Capsule())
                .animation(.easeOut(duration: 0.2), value: shares)
            }
            .frame(height: 8)
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 12) {
                    ForEach(shares) { share in
                        HStack(spacing: 4) {
                            Circle().fill(share.color).frame(width: 8, height: 8)
                            Text("\(share.name) \(Int((share.fraction / total * 100).rounded()))%")
                                .font(.caption2.monospacedDigit())
                                .foregroundStyle(Theme.softText(scheme))
                                .lineLimit(1)
                        }
                    }
                }
            }
        }
        .padding(16)
        .soft(26)
    }
}
