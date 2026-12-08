import SwiftUI
import UIKit

// Your smart lights, in the same look as the remote: Sync with TV first, then brightness on the same
// rotary dial as the volume, colour on a thin spectrum, and your lights in one list, each with its
// switch and what it follows during the TV sync. Hold a light for Blink, Key and Forget.
@MainActor
struct LightsView: View {
    @StateObject private var bus = LightBus()
    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var scheme
    @State private var brightness = 80        // percent, 10-100
    @State private var hue = 28.0             // degrees
    @State private var white: Int?            // a white (kelvin) instead of a colour
    @State private var syncing = false
    @State private var keyFor: Light?
    @State private var addingMi = false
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
                        Chip(title: bus.scanning ? "Scanning…" : "Scan for lights", selected: true) {
                            Task { await bus.scan() }
                        }
                        .disabled(bus.scanning)
                        Chip(title: "Add Mi Home light", selected: true) { addingMi = true }
                        Spacer()
                    }
                    if let message = bus.message {
                        Text(message)
                            .font(.system(size: 13))
                            .foregroundStyle(Theme.soft(scheme))
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    Text("Philips WiZ: in the WiZ app, Settings → Security → turn on \"Allow local communication\". "
                         + "Mi / Yeelight lamps: in the Yeelight app, open the lamp → Settings → turn on \"LAN Control\". "
                         + "Lights only work on the same Wi-Fi as this iPhone. Hold a light for Blink, Key and Forget.")
                        .font(.system(size: 12))
                        .foregroundStyle(Theme.soft(scheme).opacity(0.8))
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.top, 4)
                }
                .padding(.horizontal, 20)
                .padding(.top, 28)
                .padding(.bottom, 40)
            }
            .scrollIndicators(.hidden)
        }
        .onChange(of: brightness) { _, _ in sendPick() }
        .onChange(of: hue) { _, _ in sendPick() }
        .onChange(of: white) { _, _ in sendPick() }
        .task { if bus.lights.isEmpty { await bus.scan() } }
        .fullScreenCover(isPresented: $syncing) {
            SyncView(bus: bus)
        }
        .sheet(item: $keyFor) { light in
            MiKeyView(bus: bus, light: light)
        }
        .sheet(isPresented: $addingMi) {
            MiKeyView(bus: bus, light: nil)
        }
    }

    // MARK: Pieces

    private var usable: [Light] { bus.lights.filter { !$0.needsKey } }

    private var header: some View {
        HStack(alignment: .bottom, spacing: 10) {
            VStack(alignment: .leading, spacing: 4) {
                Caption("Living room")
                Text("Lights")
                    .font(.system(size: 30, weight: .semibold))
                    .tracking(-0.6)
                    .foregroundStyle(Theme.ink(scheme))
            }
            Spacer()
            if !usable.isEmpty {
                Text("\(usable.filter(\.on).count) of \(usable.count) on")
                    .font(.system(size: 13))
                    .foregroundStyle(Theme.soft(scheme))
                    .frame(height: 44)
            }
            CircleButton(symbol: "xmark", size: 44) { dismiss() }
        }
    }

    private var syncCard: some View {
        Button {
            haptic(.medium)
            syncing = true
        } label: {
            HStack(spacing: 14) {
                VStack(alignment: .leading, spacing: 3) {
                    Text("Sync with TV")
                        .font(.system(size: 17, weight: .semibold))
                        .foregroundStyle(Theme.ink(scheme))
                    Text("Lights follow the colours on screen")
                        .font(.system(size: 13))
                        .foregroundStyle(Theme.soft(scheme))
                }
                Spacer()
                Image(systemName: "play.fill")
                    .font(.system(size: 16))
                    .foregroundStyle(.white)
                    .frame(width: 46, height: 46)
                    .background(Circle().fill(Theme.accent))
            }
            .padding(.leading, 20)
            .padding(.trailing, 16)
            .padding(.vertical, 18)
            .background(
                LinearGradient(colors: [Color(hex: 0xFF4D4D).opacity(0.16), Color(hex: 0x4DDB6A).opacity(0.10),
                                        Color(hex: 0xFFD23F).opacity(0.12)],
                               startPoint: .leading, endPoint: .trailing)
                    .clipShape(RoundedRectangle(cornerRadius: Theme.radius, style: .continuous))
            )
            .card()
            .opacity(bus.lights.isEmpty ? 0.5 : 1)
        }
        .buttonStyle(Pressable())
        .disabled(bus.lights.isEmpty)
    }

    private var brightnessCard: some View {
        let anyOn = usable.contains { $0.on }
        return HStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 0) {
                Caption("Brightness")
                HStack(alignment: .firstTextBaseline, spacing: 2) {
                    Text(String(brightness))
                        .font(.system(size: 64, weight: .thin).monospacedDigit())
                        .tracking(-2)
                        .contentTransition(.numericText())
                        .animation(.easeOut(duration: 0.15), value: brightness)
                    Text("%")
                        .font(.system(size: 24, weight: .light))
                        .foregroundStyle(Theme.soft(scheme))
                }
                .foregroundStyle(Theme.ink(scheme))
                .padding(.top, 6)
                .padding(.bottom, 8)
                HStack(spacing: 8) {
                    Chip(title: "On", selected: anyOn) { bus.setAllPower(true) }
                    Chip(title: "Off", selected: !anyOn) { bus.setAllPower(false) }
                }
            }
            Spacer(minLength: 0)
            Knob(value: Double(brightness - 10) / 90, steps: 90, dimmed: !anyOn,
                 step: { brightness = min(100, max(10, brightness + $0)) })
        }
        .padding(.leading, 22)
        .padding(.trailing, 10)
        .padding(.vertical, 10)
        .card()
    }

    private var colourCard: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Caption("Colour")
                Spacer()
                Text(colourName)
                    .font(.system(size: 13))
                    .foregroundStyle(Theme.ink(scheme))
            }
            HueBar(hue: $hue, active: white == nil) { white = nil }
                .padding(.vertical, 20)
                .padding(.horizontal, 4)
            HStack(spacing: 8) {
                Chip(title: "Warm white", swatch: Color(hex: 0xFFE2B8), selected: white == 2700) { white = 2700 }
                Chip(title: "Daylight", swatch: Color(hex: 0xEEF3FF), selected: white == 5000) { white = 5000 }
            }
        }
        .padding(.horizontal, 20)
        .padding(.top, 18)
        .padding(.bottom, 20)
        .card()
    }

    private var lightsCard: some View {
        VStack(spacing: 0) {
            if bus.lights.isEmpty {
                Text(bus.scanning ? "Looking on your Wi-Fi…" : "No lights yet. Tap Scan for lights.")
                    .font(.system(size: 15))
                    .foregroundStyle(Theme.soft(scheme))
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 28)
            }
            ForEach(Array(bus.lights.enumerated()), id: \.element.id) { index, light in
                if index > 0 {
                    Rectangle().fill(Theme.hairline(scheme)).frame(height: 0.5).padding(.leading, 68)
                }
                lightRow(light)
            }
        }
        .card()
    }

    private func lightRow(_ light: Light) -> some View {
        let lit = light.on && !light.needsKey
        return HStack(spacing: 12) {
            Image(systemName: lit ? "lightbulb.fill" : "lightbulb")
                .font(.system(size: 16))
                .foregroundStyle(lit ? Theme.accent : Theme.faint(scheme))
                .frame(width: 40, height: 40)
                .background(Circle().fill(lit ? Theme.accent.opacity(0.15) : Theme.raised(scheme)))
            VStack(alignment: .leading, spacing: 2) {
                Text(light.name)
                    .font(.system(size: 15))
                    .foregroundStyle(Theme.ink(scheme))
                    .lineLimit(1)
                if light.needsKey {
                    Text(light.brand + " · needs its key")
                        .font(.system(size: 12))
                        .foregroundStyle(Theme.soft(scheme))
                } else {
                    Menu {
                        Picker("During Sync with TV", selection: Binding(
                            get: { light.follows?.rawValue ?? "auto" },
                            set: { bus.setFollow(light, Follow(rawValue: $0)) })) {
                            Text("Automatic (\(bus.follow(of: light).title))").tag("auto")
                            ForEach(Follow.allCases) { follow in Text(follow.title).tag(follow.rawValue) }
                        }
                    } label: {
                        HStack(spacing: 4) {
                            Text(light.ip + " · follows " + bus.follow(of: light).title.lowercased())
                                .lineLimit(1)
                            Image(systemName: "chevron.down").font(.system(size: 8, weight: .semibold))
                        }
                        .font(.system(size: 12))
                        .foregroundStyle(Theme.soft(scheme))
                    }
                }
            }
            Spacer(minLength: 6)
            if light.needsKey {
                Chip(title: "Add key", selected: true) { keyFor = light }
            } else {
                Toggle("", isOn: Binding(get: { light.on }, set: { bus.setPower(light, $0) }))
                    .labelsHidden()
                    .tint(Theme.accent)
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 14)
        .contentShape(Rectangle())
        .contextMenu {
            Button { bus.blink(light) } label: { Label("Blink", systemImage: "light.beacon.max") }
            if light.kind == .mi {
                Button { keyFor = light } label: { Label("Key", systemImage: "key") }
            }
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

// The key (and, for a light the scan didn't find, the address and a name) of a Mi Home light.
@MainActor
struct MiKeyView: View {
    @ObservedObject var bus: LightBus
    let light: Light?
    @Environment(\.dismiss) private var dismiss
    @State private var ip = ""
    @State private var name = ""
    @State private var key = ""
    @State private var working = false
    @State private var problem: String?

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    if let light {
                        LabeledContent("IP address", value: light.ip)
                        if let did = light.deviceID { LabeledContent("ID", value: String(did)) }
                    } else {
                        TextField("IP address, like 192.168.1.23", text: $ip)
                            .keyboardType(.numbersAndPunctuation)
                        TextField("Name (optional)", text: $name)
                    }
                    TextField("Key: 32 letters and numbers", text: $key)
                        .font(.system(.body, design: .monospaced))
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                } footer: {
                    Text("The key comes from the Xiaomi key tool on your Mac. Find the line in its list with the same ID "
                         + "(or IP) as this light, and copy the TOKEN from that line.")
                }
                Section {
                    Button {
                        Task { await save() }
                    } label: {
                        HStack {
                            Text("Connect")
                            Spacer()
                            if working { ProgressView() }
                        }
                    }
                    .disabled(working || key.filter { !$0.isWhitespace }.count != 32 || (light == nil && ip.isEmpty))
                    if let problem {
                        Label(problem, systemImage: "exclamationmark.triangle.fill").foregroundStyle(.red)
                    }
                }
            }
            .navigationTitle(light?.name ?? "Add a Mi Home light")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
            }
            .onAppear { key = light?.token ?? "" }
        }
    }

    private func save() async {
        working = true
        problem = nil
        let result: String?
        if let light {
            result = await bus.setKey(light, key)
        } else {
            result = await bus.addMi(ip: ip, key: key, name: name)
        }
        working = false
        if let result { problem = result } else { haptic(); dismiss() }
    }
}

// Full screen while the lights follow the TV: the camera's view, the TV's outline once it's found
// (no box to line up: put the iPhone anywhere the TV is in view), the colours, and Stop.
@MainActor
struct SyncView: View {
    @ObservedObject var bus: LightBus
    @StateObject private var sampler = ColorSampler()
    @Environment(\.dismiss) private var dismiss
    @State private var intensity = 0.6
    @State private var pulse = false

    var body: some View {
        GeometryReader { geo in
            let outline = outlinePath(in: geo.size)
            ZStack {
                Color.black
                CameraPreview(session: sampler.session)
                    .frame(width: geo.size.width, height: geo.size.height)
                    .opacity(0.85)
                    // Tap the TV to show where it is.
                    .onTapGesture(coordinateSpace: .local) { location in
                        haptic()
                        sampler.pick(at: framePoint(location, in: geo.size))
                    }
                // Darken everything but the TV, so it's clear what's being read.
                Rectangle()
                    .fill(.black.opacity(sampler.looking ? 0.25 : 0.55))
                    .mask {
                        Rectangle()
                            .overlay { outline.fill(.black).blendMode(.destinationOut) }
                            .compositingGroup()
                    }
                    .animation(.easeOut(duration: 0.4), value: sampler.looking)
                    .allowsHitTesting(false)
                outline
                    .stroke(sampler.lost ? Color.white.opacity(0.7) : Theme.accent,
                            style: StrokeStyle(lineWidth: 2.5, lineJoin: .round, dash: sampler.lost ? [8, 6] : []))
                    .shadow(color: Theme.accent.opacity(sampler.lost ? 0 : 0.8), radius: 10)
                    .opacity(sampler.looking ? 0 : 1)
                    .animation(.easeOut(duration: 0.4), value: sampler.screen)
                    .allowsHitTesting(false)

                VStack(spacing: 12) {
                    HStack(spacing: 8) {
                        if sampler.looking {
                            Circle().fill(Theme.accent).frame(width: 7, height: 7)
                                .opacity(pulse ? 0.25 : 1)
                                .animation(.easeInOut(duration: 0.6).repeatForever(), value: pulse)
                                .onAppear { pulse = true }
                        }
                        Text(status)
                            .font(.system(size: 15, weight: .medium))
                            .foregroundStyle(.white)
                    }
                    .padding(.horizontal, 16)
                    .frame(height: 38)
                    .card(19)
                    .padding(.top, 62)
                    Text(tip)
                        .font(.system(size: 13))
                        .foregroundStyle(.white.opacity(0.8))
                        .shadow(color: .black.opacity(0.6), radius: 3)
                        .multilineTextAlignment(.center)
                        .allowsHitTesting(false)
                    Spacer()
                        .allowsHitTesting(false)
                    ColourShares(shares: sampler.shares)
                    lightChips
                    if sampler.denied {
                        Text("Camera access is off. Turn it on in Settings → TV Remote → Camera.")
                            .font(.footnote)
                            .foregroundStyle(.white)
                    }
                    controls
                    Button {
                        haptic()
                        dismiss()
                    } label: {
                        Text("Stop")
                            .font(.system(size: 17, weight: .semibold))
                            .foregroundStyle(.black)
                            .frame(maxWidth: .infinity)
                            .frame(height: 54)
                            .background(Capsule().fill(.white))
                    }
                    .buttonStyle(Pressable())
                    .padding(.bottom, 36)
                }
                .padding(.horizontal, 18)
            }
            .frame(width: geo.size.width, height: geo.size.height)
        }
        .ignoresSafeArea()
        .environment(\.colorScheme, .dark)
        .onChange(of: intensity) { _, value in sampler.intensity = value }
        .onChange(of: sampler.screen) { _, found in if found != nil { haptic(.medium) } }
        .onAppear {
            UIApplication.shared.isIdleTimerDisabled = true
            sampler.intensity = intensity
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

    // Each light that's on, with the colour it's showing now.
    private var lightChips: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 10) {
                ForEach(bus.lights.filter { $0.on && !$0.needsKey }) { light in
                    let reading = sampler.scene[bus.follow(of: light)] ?? sampler.scene[.whole]
                    let colour = reading.map { Color(red: $0.r, green: $0.g, blue: $0.b) } ?? .gray
                    HStack(spacing: 8) {
                        Circle()
                            .fill(colour)
                            .frame(width: 22, height: 22)
                            .shadow(color: colour.opacity(0.9), radius: 8)
                        VStack(alignment: .leading, spacing: 0) {
                            Text(light.name).font(.caption.weight(.semibold))
                            Text(bus.follow(of: light).title).font(.caption2).opacity(0.75)
                        }
                    }
                    .foregroundStyle(.white)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 7)
                    .card(20)
                    .animation(.easeOut(duration: 0.15), value: reading?.r)
                }
            }
        }
    }

    private var tip: String {
        if let hint = sampler.hint { return hint + (sampler.lost ? ". Or tap the TV." : ".") }
        if sampler.looking { return "Keep the iPhone still, with the TV playing." }
        return "Wrong place? Tap the TV."
    }

    // A point on the screen as a point of the camera picture (0-1 across and down).
    private func framePoint(_ location: CGPoint, in size: CGSize) -> CGPoint {
        let fw = max(1, sampler.frameSize.width), fh = max(1, sampler.frameSize.height)
        let scale = max(size.width / fw, size.height / fh)
        let ox = (fw * scale - size.width) / 2, oy = (fh * scale - size.height) / 2
        return CGPoint(x: (location.x + ox) / (fw * scale), y: (location.y + oy) / (fh * scale))
    }

    private var status: String {
        if sampler.looking { return "Finding your TV…" }
        return sampler.lost ? "Couldn't find the TV" : "Following your TV"
    }

    // The TV's outline on the screen: the corners found in the camera picture, placed where the
    // preview (which fills the screen and crops the rest) shows them. The middle of the picture if the
    // TV wasn't found.
    private func outlinePath(in size: CGSize) -> Path {
        let corners = sampler.screen ?? [CGPoint(x: 0.1, y: 0.3), CGPoint(x: 0.9, y: 0.3),
                                         CGPoint(x: 0.9, y: 0.6), CGPoint(x: 0.1, y: 0.6)]
        let fw = max(1, sampler.frameSize.width), fh = max(1, sampler.frameSize.height)
        let scale = max(size.width / fw, size.height / fh)
        let ox = (fw * scale - size.width) / 2, oy = (fh * scale - size.height) / 2
        var path = Path()
        for (n, p) in corners.enumerated() {
            let point = CGPoint(x: p.x * fw * scale - ox, y: p.y * fh * scale - oy)
            if n == 0 { path.move(to: point) } else { path.addLine(to: point) }
        }
        path.closeSubpath()
        return path
    }

    // Colour strength, a thin line with a round handle.
    private var controls: some View {
        VStack(alignment: .leading, spacing: 16) {
            LineSlider(title: "Colour strength", value: $intensity, range: 0...1,
                       text: "\(Int((intensity * 100).rounded()))%")
            Chip(title: sampler.looking ? "Finding TV…" : "Find TV again", selected: true) { sampler.findAgain() }
                .disabled(sampler.looking)
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 18)
        .card(26)
    }
}

// A caption and value over a thin line that fills orange up to a round white handle.
@MainActor
struct LineSlider: View {
    let title: String
    @Binding var value: Double
    let range: ClosedRange<Double>
    let text: String
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        VStack(spacing: 12) {
            HStack {
                Caption(title)
                Spacer()
                Text(text)
                    .font(.system(size: 13).monospacedDigit())
                    .foregroundStyle(Theme.ink(scheme))
            }
            GeometryReader { geo in
                let width = geo.size.width
                let f = (value - range.lowerBound) / (range.upperBound - range.lowerBound)
                ZStack(alignment: .leading) {
                    Capsule().fill(Theme.faint(scheme)).frame(height: 4)
                    Capsule().fill(Theme.accent).frame(width: max(4, width * CGFloat(f)), height: 4)
                    Circle()
                        .fill(.white)
                        .frame(width: 24, height: 24)
                        .shadow(color: .black.opacity(0.3), radius: 4, y: 2)
                        .offset(x: width * CGFloat(f) - 12)
                }
                .frame(maxHeight: .infinity)
                .contentShape(Rectangle())
                .gesture(
                    DragGesture(minimumDistance: 0)
                        .onChanged { g in
                            let k = min(1, max(0, g.location.x / max(1, width)))
                            value = range.lowerBound + Double(k) * (range.upperBound - range.lowerBound)
                        }
                )
            }
            .frame(height: 24)
        }
    }
}

// How much of the screen each colour covers, as one bar with the names and percentages under it.
struct ColourShares: View {
    let shares: [Share]

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Caption("Colours on screen")
            GeometryReader { geo in
                let total = max(0.0001, shares.reduce(0) { $0 + $1.fraction })
                HStack(spacing: 2) {
                    ForEach(shares) { share in
                        Rectangle()
                            .fill(share.color)
                            .frame(width: max(2, geo.size.width * share.fraction / total - 2))
                    }
                }
                .clipShape(Capsule())
                .animation(.easeOut(duration: 0.2), value: shares)
            }
            .frame(height: 6)
            FlowRow(shares: shares)
        }
        .padding(16)
        .card(22)
    }
}

private struct FlowRow: View {
    let shares: [Share]
    var body: some View {
        let total = max(0.0001, shares.reduce(0) { $0 + $1.fraction })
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
}
