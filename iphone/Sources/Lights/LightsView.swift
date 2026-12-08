import SwiftUI
import UIKit

// Your smart lights, in the remote's look: Sync with TV on a pink gradient, brightness in dotted digits
// on a green one over a tick ruler, colour on a thin spectrum, and your lights in one card, each with its
// switch and what it follows during the TV sync. Hold a light for Blink and Forget.
@MainActor
struct LightsView: View {
    @StateObject private var bus = LightBus()
    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var scheme
    @State private var brightness = 80        // percent, 10-100
    @State private var hue = 28.0             // degrees
    @State private var white: Int?            // a white (kelvin) instead of a colour
    @State private var syncing = false
    @State private var settleSend: Task<Void, Never>?

    var body: some View {
        ZStack {
            Backdrop()
            ScrollView {
                VStack(spacing: 14) {
                    header
                    syncCard
                    if !bus.lights.isEmpty {
                        brightnessCard
                        colourCard
                    }
                    lightsCard
                    HStack(spacing: 8) {
                        Chip(title: bus.scanning ? "Scanning…" : "Scan for lights") { Task { await bus.scan() } }
                            .disabled(bus.scanning)
                        Spacer()
                    }
                    if let message = bus.message {
                        Caption(message).frame(maxWidth: .infinity, alignment: .leading)
                    }
                    Text("Philips WiZ: in the WiZ app, Settings → Security → turn on \"Allow local communication\". "
                         + "Yeelight lamps: in the Yeelight app, open the lamp → Settings → turn on \"LAN Control\". "
                         + "Lights only work on the same Wi-Fi as this iPhone.")
                        .font(.system(size: 12))
                        .foregroundStyle(Theme.soft(scheme).opacity(0.8))
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .padding(.horizontal, 18)
                .padding(.top, 28)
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

    private var header: some View {
        HStack(alignment: .center) {
            VStack(alignment: .leading, spacing: 2) {
                Caption(bus.lights.isEmpty ? "Your lights" : "\(bus.lights.filter(\.on).count) of \(bus.lights.count) on")
                Text("Lights")
                    .font(.system(size: 34))
                    .tracking(-1.4)
                    .foregroundStyle(Theme.ink(scheme))
            }
            Spacer()
            CircleButton(symbol: "xmark", size: 48) { dismiss() }
        }
    }

    // Pink gradient, rings round a lime dot, and a white play button: start the TV sync.
    private var syncCard: some View {
        Button {
            haptic(.medium)
            syncing = true
        } label: {
            ZStack {
                ZStack {
                    ForEach([104.0, 68.0], id: \.self) { d in
                        Circle().strokeBorder(.white.opacity(d > 100 ? 0.35 : 0.55), lineWidth: 1).frame(width: d, height: d)
                    }
                    Circle().fill(.white.opacity(0.85)).frame(width: 36, height: 36)
                    Circle().fill(Theme.lime).frame(width: 15, height: 15)
                }
                .offset(y: 8)
                VStack(alignment: .leading) {
                    HStack(alignment: .top) {
                        Text("Sync with\nyour TV")
                            .font(.system(size: 20))
                            .tracking(-0.5)
                        Spacer()
                        Image(systemName: "play.fill")
                            .font(.system(size: 15))
                            .foregroundStyle(Color(hex: 0x1D1D1F))
                            .frame(width: 44, height: 44)
                            .background(Circle().fill(.white))
                    }
                    Spacer()
                    Text("Your TV flashes once to match its colours")
                        .font(.system(size: 12))
                        .opacity(0.85)
                }
                .foregroundStyle(.white)
                .padding(18)
            }
            .frame(height: 210)
            .background(Aura(palette: .blossom))
            .opacity(bus.lights.isEmpty ? 0.5 : 1)
        }
        .buttonStyle(Pressable())
        .disabled(bus.lights.isEmpty)
    }

    // Green gradient: the brightness in dotted digits, a ruler to drag, and All on / All off.
    private var brightnessCard: some View {
        let anyOn = bus.lights.contains { $0.on }
        return VStack(spacing: 0) {
            Text("Brightness").font(.system(size: 14)).opacity(0.9)
            DotDigits(text: String(brightness), pitch: 8)
                .frame(height: 60)
                .padding(.top, 14)
            Ruler(value: Double(brightness - 10) / 90, steps: 90) { brightness = min(100, max(10, brightness + $0)) }
                .padding(.top, 14)
                .padding(.horizontal, 6)
            HStack(spacing: 10) {
                pane("All on", detail: "\(bus.lights.count) light\(bus.lights.count == 1 ? "" : "s")", lit: anyOn) { bus.setAllPower(true) }
                pane("All off", detail: " ", lit: !anyOn) { bus.setAllPower(false) }
            }
            .padding(.top, 16)
        }
        .foregroundStyle(.white)
        .padding(14)
        .padding(.top, 4)
        .frame(maxWidth: .infinity)
        .background(Aura(palette: .meadow))
    }

    // A frosted pane on a gradient card, like the small cards inside the references' big ones.
    private func pane(_ title: String, detail: String, lit: Bool, action: @escaping () -> Void) -> some View {
        Button {
            haptic()
            action()
        } label: {
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).font(.system(size: 14))
                    Text(detail).font(.system(size: 11)).opacity(0.75)
                }
                Spacer()
                Circle().fill(lit ? Theme.lime : .white.opacity(0.3)).frame(width: 9, height: 9).padding(.top, 4)
            }
            .foregroundStyle(.white)
            .padding(14)
            .background(RoundedRectangle(cornerRadius: 24, style: .continuous).fill(.white.opacity(0.18)))
            .overlay(RoundedRectangle(cornerRadius: 24, style: .continuous).strokeBorder(.white.opacity(0.25), lineWidth: 0.8))
        }
        .buttonStyle(Pressable())
    }

    private var colourCard: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Caption("Colour")
                Spacer()
                Text(colourName).font(.system(size: 13)).foregroundStyle(Theme.ink(scheme))
            }
            HueBar(hue: $hue, active: white == nil) { white = nil }
                .padding(.vertical, 20)
                .padding(.horizontal, 4)
            HStack(spacing: 8) {
                Chip(title: "Warm white", swatch: Color(hex: 0xFFE2B8), selected: white == 2700) { white = 2700 }
                Chip(title: "Daylight", swatch: Color(hex: 0xEEF3FF), selected: white == 5000) { white = 5000 }
            }
        }
        .padding(20)
        .card()
    }

    private var lightsCard: some View {
        VStack(spacing: 0) {
            if bus.lights.isEmpty {
                Caption(bus.scanning ? "Looking on your Wi-Fi…" : "No lights yet. Tap Scan for lights.")
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 28)
            }
            ForEach(Array(bus.lights.enumerated()), id: \.element.id) { index, light in
                if index > 0 {
                    Rectangle().fill(Theme.hairline(scheme)).frame(height: 0.5).padding(.leading, 70)
                }
                lightRow(light)
            }
        }
        .card()
    }

    private func lightRow(_ light: Light) -> some View {
        HStack(spacing: 12) {
            Image(systemName: light.on ? "lightbulb.fill" : "lightbulb")
                .font(.system(size: 15))
                .foregroundStyle(light.on ? Color(hex: 0x1D1D1F) : Theme.soft(scheme))
                .frame(width: 40, height: 40)
                .modifier(CircleFace(lit: light.on))
            VStack(alignment: .leading, spacing: 2) {
                Text(light.name)
                    .font(.system(size: 15))
                    .foregroundStyle(Theme.ink(scheme))
                    .lineLimit(1)
                Menu {
                    Picker("During Sync with TV", selection: Binding(
                        get: { light.follows?.rawValue ?? "auto" },
                        set: { bus.setFollow(light, Follow(rawValue: $0)) })) {
                        Text("Automatic (\(bus.follow(of: light).title))").tag("auto")
                        ForEach(Follow.allCases) { follow in Text(follow.title).tag(follow.rawValue) }
                    }
                } label: {
                    HStack(spacing: 4) {
                        Text("Follows " + bus.follow(of: light).title.lowercased()).lineLimit(1)
                        Image(systemName: "chevron.down").font(.system(size: 8, weight: .semibold))
                    }
                    .font(.system(size: 12))
                    .foregroundStyle(Theme.soft(scheme))
                }
            }
            Spacer(minLength: 6)
            Toggle("", isOn: Binding(get: { light.on }, set: { bus.setPower(light, $0) }))
                .labelsHidden()
                .tint(Theme.lime)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 14)
        .contentShape(Rectangle())
        .contextMenu {
            Button { bus.blink(light) } label: { Label("Blink", systemImage: "light.beacon.max") }
            Button(role: .destructive) { bus.forget(light) } label: { Label("Forget", systemImage: "trash") }
        }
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

// While the lights follow the TV, in the dark look of the references: the camera in a 3:4 card with the
// TV's outline (tap the TV if it's wrong), a gradient card per light in the colour it's showing now,
// what's on screen, and a glass bar with the colour strength, Find TV again and Stop.
@MainActor
struct SyncView: View {
    @ObservedObject var bus: LightBus
    @StateObject private var sampler = ColorSampler()
    @Environment(\.dismiss) private var dismiss
    @State private var strength = 60          // percent

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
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
        .environment(\.colorScheme, .dark)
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
                    .font(.system(size: 34))
                    .tracking(-1.4)
                    .foregroundStyle(.white)
                    .contentTransition(.opacity)
            }
            Spacer()
            CircleButton(symbol: "xmark", size: 48) { dismiss() }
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
                .foregroundStyle(.white.opacity(0.85))
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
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
        return sampler.calibrated ? "Locked to your TV's screen and colours. Wrong place? Tap the TV." : "Wrong place? Tap the TV."
    }

    // One light: a gradient in the colour it's showing, its brightness in dotted digits.
    private func lightCard(_ light: Light) -> some View {
        let reading = sampler.scene[bus.follow(of: light)] ?? sampler.scene[.whole]
        let colour = reading.map { Color(red: $0.white ? 1 : $0.r, green: $0.white ? 0.82 : $0.g, blue: $0.white ? 0.6 : $0.b) }
            ?? Color(hex: 0x3C4F8F)
        return VStack(spacing: 6) {
            Image(systemName: "lightbulb").font(.system(size: 15))
            Text(light.name).font(.system(size: 13)).lineLimit(1)
            DotDigits(text: String(Int(((reading?.brightness ?? 0) * 100).rounded())), pitch: 5)
                .frame(height: 36)
            Text(bus.follow(of: light).title).font(.system(size: 11)).opacity(0.75)
        }
        .foregroundStyle(.white)
        .padding(.vertical, 18)
        .frame(maxWidth: .infinity)
        .background(Aura(palette: .custom(colour), radius: 32))
        .background(RoundedRectangle(cornerRadius: 32, style: .continuous).fill(Color(hex: 0x0D1530)))
        .animation(.easeOut(duration: 0.2), value: reading?.r)
    }

    // The glass bar: colour strength on a ruler, and Stop.
    private var controls: some View {
        VStack(spacing: 12) {
            HStack {
                Caption("Colour strength")
                Spacer()
                Text("\(strength)%").font(.system(size: 13).monospacedDigit()).foregroundStyle(.white)
            }
            Ruler(value: Double(strength) / 100, steps: 100) { strength = min(100, max(0, strength + $0 * 2)) }
            Button {
                haptic(.medium)
                dismiss()
            } label: {
                Text("Stop")
                    .font(.system(size: 17))
                    .foregroundStyle(.black)
                    .frame(maxWidth: .infinity)
                    .frame(height: 54)
                    .background(Capsule().fill(.white))
            }
            .buttonStyle(Pressable())
        }
        .padding(16)
        .glass(32)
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
                                .foregroundStyle(.white)
                                .lineLimit(1)
                        }
                    }
                }
            }
        }
        .padding(16)
        .card(26)
    }
}
