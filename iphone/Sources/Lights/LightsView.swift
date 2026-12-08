import SwiftUI
import UIKit

// Your smart lights, all in one place, on warm glass: Sync with TV at the top, all on / all off,
// brightness and colour as tapes you drag, then each light with its switch and what it follows
// during the TV sync. Hold a light for Blink, Key and Forget.
@MainActor
struct LightsView: View {
    @StateObject private var bus = LightBus()
    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var scheme
    @State private var brightness = 80.0     // percent
    @State private var hue = 30.0            // degrees; runs on past 360 so the tape never jumps back
    @State private var white = false         // plain white instead of a colour
    @State private var syncing = false
    @State private var keyFor: Light?
    @State private var addingMi = false
    @State private var settleSend: Task<Void, Never>?

    private struct Preset: Identifiable {
        let name: String
        let hue: Double?   // nil: white
        var id: String { name }
    }

    private static let presets: [Preset] = [
        Preset(name: "White", hue: nil), Preset(name: "Red", hue: 0), Preset(name: "Orange", hue: 28),
        Preset(name: "Yellow", hue: 50), Preset(name: "Green", hue: 120), Preset(name: "Cyan", hue: 185),
        Preset(name: "Blue", hue: 225), Preset(name: "Purple", hue: 275), Preset(name: "Pink", hue: 320),
    ]

    var body: some View {
        ZStack {
            Backdrop(mood: .lights)
            ScrollView {
                VStack(spacing: 14) {
                    header
                    syncCard
                    if !bus.lights.isEmpty {
                        powerRow
                        brightnessCard
                        colourCard
                    }
                    sectionTitle("Your lights")
                    if bus.lights.isEmpty {
                        Text(bus.scanning ? "Looking on your Wi-Fi…" : "No lights yet. Tap Scan.")
                            .font(.system(size: 15))
                            .foregroundStyle(Theme.soft(scheme))
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 26)
                            .card(24)
                    }
                    ForEach(bus.lights) { light in lightRow(light) }
                    addRow
                    if let message = bus.message {
                        Text(message)
                            .font(.system(size: 13))
                            .foregroundStyle(Theme.soft(scheme))
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    help
                }
                .padding(.horizontal, 18)
                .padding(.top, 26)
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

    private var header: some View {
        let usable = bus.lights.filter { !$0.needsKey }
        let on = usable.filter(\.on).count
        return HStack(alignment: .center, spacing: 10) {
            VStack(alignment: .leading, spacing: 0) {
                Text("Living room")
                    .font(.system(size: 15))
                    .foregroundStyle(Theme.soft(scheme))
                Text("Lights")
                    .font(.system(size: 32))
                    .tracking(-0.8)
                    .foregroundStyle(Theme.ink(scheme))
            }
            Spacer()
            if !usable.isEmpty {
                HStack(spacing: 6) {
                    Circle().fill(on > 0 ? Theme.amber : Theme.soft(scheme)).frame(width: 7, height: 7)
                    Text("\(on) of \(usable.count) on")
                        .font(.system(size: 14))
                        .foregroundStyle(Theme.ink(scheme).opacity(0.75))
                }
                .padding(.horizontal, 13)
                .frame(height: 34)
                .card(17)
            }
            CircleButton(symbol: "xmark", size: 42) { dismiss() }
        }
    }

    private var syncCard: some View {
        Button {
            haptic(.medium)
            syncing = true
        } label: {
            HStack(spacing: 14) {
                ZStack {
                    Circle()
                        .fill(AngularGradient(colors: [.red, .orange, .yellow, .green, .cyan, .blue, .purple, .red],
                                              center: .center))
                        .blur(radius: 1)
                    Circle().fill(.black.opacity(0.18))
                    Image(systemName: "tv")
                        .font(.system(size: 19, weight: .medium))
                        .foregroundStyle(.white)
                }
                .frame(width: 52, height: 52)
                .overlay(Circle().stroke(.white.opacity(0.6), lineWidth: 1))
                .shadow(color: .purple.opacity(0.35), radius: 12, y: 4)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Sync with TV")
                        .font(.system(size: 18, weight: .medium))
                        .foregroundStyle(Theme.ink(scheme))
                    Text("Your lights follow the colours on screen")
                        .font(.system(size: 12))
                        .foregroundStyle(Theme.soft(scheme))
                }
                Spacer()
                Image(systemName: "chevron.right")
                    .font(.system(size: 14, weight: .medium))
                    .foregroundStyle(Theme.soft(scheme))
            }
            .padding(16)
            .card(28)
            .opacity(bus.lights.isEmpty ? 0.5 : 1)
        }
        .buttonStyle(Pressable())
        .disabled(bus.lights.isEmpty)
    }

    private var powerRow: some View {
        HStack(spacing: 10) {
            pill("All on", symbol: "lightbulb.fill", tint: Theme.amber) { bus.setAllPower(true) }
            pill("All off", symbol: "lightbulb.slash", tint: nil) { bus.setAllPower(false) }
        }
    }

    private var brightnessCard: some View {
        VStack(alignment: .leading, spacing: 6) {
            cardTitle("Brightness", symbol: "sun.max", hint: "Drag the tape")
            TapeDial(value: brightness, range: 10...100, spacing: 9, accent: Theme.amber,
                     readout: String(Int(brightness)), unit: "%",
                     step: { brightness = min(100, max(10, brightness + Double($0))) })
                .padding(.horizontal, -6)
        }
        .padding(.horizontal, 18)
        .padding(.top, 16)
        .padding(.bottom, 4)
        .card()
    }

    private var colourCard: some View {
        VStack(alignment: .leading, spacing: 6) {
            cardTitle("Colour", symbol: "paintpalette", hint: white ? "White" : colourName)
            TapeDial(value: hue / 5, range: 0...71, wraps: true, major: 6, spacing: 10,
                     tickColor: { Color(hue: Double($0) * 5 / 360, saturation: 0.8, brightness: 1) },
                     label: { _ in "" }, readout: "", knob: white ? Color(white: 0.92) : currentColour,
                     step: { delta in
                         white = false
                         hue += Double(delta) * 5
                     })
                .padding(.horizontal, -6)
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 10) {
                    ForEach(Self.presets) { preset in
                        Button {
                            haptic()
                            choose(preset.hue)
                        } label: {
                            let colour = preset.hue.map { Color(hue: $0 / 360, saturation: 0.85, brightness: 1) }
                                ?? Color(hex: 0xFFF4E0)
                            let chosen = preset.hue == nil ? white : (!white && closeTo(preset.hue ?? 0))
                            Circle()
                                .fill(colour)
                                .frame(width: 30, height: 30)
                                .overlay(Circle().stroke(.white.opacity(0.8), lineWidth: 1))
                                .padding(4)
                                .overlay(Circle().stroke(Theme.ink(scheme).opacity(chosen ? 0.7 : 0), lineWidth: 1.5))
                                .shadow(color: colour.opacity(0.5), radius: 6, y: 2)
                        }
                        .buttonStyle(Pressable())
                        .accessibilityLabel(preset.name)
                    }
                }
                .padding(.vertical, 4)
                .padding(.horizontal, 2)
            }
            .padding(.bottom, 12)
        }
        .padding(.horizontal, 18)
        .padding(.top, 16)
        .card()
    }

    private func lightRow(_ light: Light) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 12) {
                let lit = light.on && !light.needsKey
                Image(systemName: lit ? "lightbulb.fill" : "lightbulb")
                    .font(.system(size: 17))
                    .foregroundStyle(lit ? Theme.amber : Theme.soft(scheme))
                    .frame(width: 44, height: 44)
                    .background(Circle().fill(lit ? Theme.amber.opacity(0.2) : Theme.pill(scheme)))
                    .shadow(color: lit ? Theme.amber.opacity(0.6) : .clear, radius: 10)
                VStack(alignment: .leading, spacing: 2) {
                    Text(light.name)
                        .font(.system(size: 16))
                        .foregroundStyle(Theme.ink(scheme))
                    Text(detail(light))
                        .font(.system(size: 12))
                        .foregroundStyle(Theme.soft(scheme))
                        .lineLimit(1)
                }
                Spacer(minLength: 6)
                if light.needsKey {
                    Button("Add key") { keyFor = light }
                        .font(.system(size: 14, weight: .medium))
                        .foregroundStyle(Theme.ink(scheme))
                        .padding(.horizontal, 14)
                        .frame(height: 34)
                        .card(17, fill: Theme.amber.opacity(0.35))
                        .buttonStyle(Pressable())
                } else {
                    Toggle("", isOn: Binding(get: { light.on }, set: { bus.setPower(light, $0) }))
                        .labelsHidden()
                        .tint(Theme.amber)
                }
            }
            if !light.needsKey {
                HStack(spacing: 8) {
                    Menu {
                        Picker("During Sync with TV", selection: Binding(
                            get: { light.follows?.rawValue ?? "auto" },
                            set: { bus.setFollow(light, Follow(rawValue: $0)) })) {
                            Text("Automatic (\(bus.follow(of: light).title))").tag("auto")
                            ForEach(Follow.allCases) { follow in Text(follow.title).tag(follow.rawValue) }
                        }
                    } label: {
                        HStack(spacing: 6) {
                            Image(systemName: "tv")
                            Text("Follows: " + bus.follow(of: light).title + (light.follows == nil ? " (auto)" : ""))
                                .lineLimit(1)
                            Image(systemName: "chevron.up.chevron.down").font(.system(size: 9, weight: .semibold))
                        }
                        .font(.system(size: 12))
                        .foregroundStyle(Theme.ink(scheme).opacity(0.75))
                        .padding(.horizontal, 12)
                        .frame(height: 30)
                        .background(Capsule().fill(Theme.pill(scheme)))
                    }
                    Spacer()
                    Button {
                        haptic()
                        bus.blink(light)
                    } label: {
                        Label("Blink", systemImage: "light.beacon.max")
                            .font(.system(size: 12))
                            .foregroundStyle(Theme.ink(scheme).opacity(0.75))
                            .padding(.horizontal, 12)
                            .frame(height: 30)
                            .background(Capsule().fill(Theme.pill(scheme)))
                    }
                    .buttonStyle(Pressable())
                }
            }
        }
        .padding(14)
        .card(26)
        .contextMenu {
            Button { bus.blink(light) } label: { Label("Blink", systemImage: "light.beacon.max") }
            if light.kind == .mi {
                Button { keyFor = light } label: { Label("Key", systemImage: "key") }
            }
            Button(role: .destructive) { bus.forget(light) } label: { Label("Forget", systemImage: "trash") }
        }
    }

    private var addRow: some View {
        HStack(spacing: 10) {
            Button {
                haptic()
                Task { await bus.scan() }
            } label: {
                HStack(spacing: 8) {
                    if bus.scanning {
                        ProgressView().controlSize(.small)
                    } else {
                        Image(systemName: "dot.radiowaves.left.and.right")
                    }
                    Text(bus.scanning ? "Scanning" : "Scan")
                }
                .font(.system(size: 15))
                .foregroundStyle(Theme.ink(scheme))
                .frame(maxWidth: .infinity)
                .frame(height: 50)
                .card(25)
            }
            .buttonStyle(Pressable())
            .disabled(bus.scanning)
            Button {
                haptic()
                addingMi = true
            } label: {
                Label("Mi Home light", systemImage: "plus")
                    .font(.system(size: 15))
                    .foregroundStyle(Theme.ink(scheme))
                    .frame(maxWidth: .infinity)
                    .frame(height: 50)
                    .card(25)
            }
            .buttonStyle(Pressable())
        }
    }

    private var help: some View {
        Text("Philips WiZ: in the WiZ app, Settings → Security → turn on \"Allow local communication\". "
             + "Mi / Yeelight lamps: in the Yeelight app, open the lamp → Settings → turn on \"LAN Control\". "
             + "Mi Home lights without that switch: tap Mi Home light and paste the light's key. "
             + "Lights only work on the same Wi-Fi as this iPhone. Hold a light for Blink, Key and Forget.")
            .font(.system(size: 12))
            .foregroundStyle(Theme.soft(scheme))
            .padding(.top, 6)
            .padding(.horizontal, 4)
    }

    private func sectionTitle(_ text: String) -> some View {
        Text(text)
            .font(.system(size: 13, weight: .medium))
            .textCase(.uppercase)
            .tracking(0.6)
            .foregroundStyle(Theme.soft(scheme))
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.top, 8)
            .padding(.leading, 4)
    }

    private func cardTitle(_ title: String, symbol: String, hint: String) -> some View {
        HStack(spacing: 10) {
            Image(systemName: symbol)
                .font(.system(size: 15, weight: .light))
                .foregroundStyle(Theme.ink(scheme))
                .frame(width: 38, height: 38)
                .card(19)
            VStack(alignment: .leading, spacing: 1) {
                Text(title)
                    .font(.system(size: 16))
                    .foregroundStyle(Theme.ink(scheme))
                Text(hint)
                    .font(.system(size: 12))
                    .foregroundStyle(Theme.soft(scheme))
            }
            Spacer()
        }
    }

    private func pill(_ title: String, symbol: String, tint: Color?, action: @escaping () -> Void) -> some View {
        Button {
            haptic()
            action()
        } label: {
            HStack(spacing: 8) {
                Image(systemName: symbol).foregroundStyle(tint ?? Theme.ink(scheme))
                Text(title).foregroundStyle(Theme.ink(scheme))
            }
            .font(.system(size: 15))
            .frame(maxWidth: .infinity)
            .frame(height: 50)
            .card(25)
        }
        .buttonStyle(Pressable())
    }

    // MARK: Colour

    private var turn: Double {
        let h = hue.truncatingRemainder(dividingBy: 360)
        return h < 0 ? h + 360 : h
    }

    private var currentColour: Color { Color(hue: turn / 360, saturation: 0.85, brightness: 1) }

    private var colourName: String {
        switch turn {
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

    private func closeTo(_ target: Double) -> Bool {
        abs(shortest(to: target)) < 3
    }

    // How far (in degrees, -180 to 180) to turn the tape from where it is to this hue.
    private func shortest(to target: Double) -> Double {
        var diff = (target - turn).truncatingRemainder(dividingBy: 360)
        if diff > 180 { diff -= 360 }
        if diff < -180 { diff += 360 }
        return diff
    }

    private func choose(_ target: Double?) {
        guard let target else {
            white = true
            return
        }
        white = false
        withAnimation(.spring(response: 0.5, dampingFraction: 0.85)) {
            hue += shortest(to: target)
        }
    }

    // Sends the colour now (at most 12 times a second while dragging), then once more when you stop,
    // so the last value always arrives.
    private func sendPick() {
        let c = UIColor(hue: turn / 360, saturation: 1, brightness: 1, alpha: 1)
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        c.getRed(&r, green: &g, blue: &b, alpha: &a)
        let level = brightness / 100
        let plain = white
        bus.setColor(r: Double(r), g: Double(g), b: Double(b), brightness: level, live: true, white: plain)
        settleSend?.cancel()
        settleSend = Task { @MainActor in
            try? await Task.sleep(nanoseconds: 250_000_000)
            guard !Task.isCancelled else { return }
            bus.setColor(r: Double(r), g: Double(g), b: Double(b), brightness: level, white: plain)
        }
    }

    private func detail(_ light: Light) -> String {
        var parts = [light.brand, light.ip]
        if let did = light.deviceID { parts.append("ID \(did)") }
        if light.needsKey { parts.append("needs its key") }
        return parts.joined(separator: " · ")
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

// Full screen while the lights follow the TV: the camera's view with a box to fit the TV in, a zoom
// slider, the colour being sent, and Stop.
@MainActor
struct SyncView: View {
    @ObservedObject var bus: LightBus
    @StateObject private var sampler = ColorSampler()
    @Environment(\.dismiss) private var dismiss
    @State private var intensity = 0.6
    @State private var zoom = 1.0
    @State private var dial = Dial.zoom

    private enum Dial { case zoom, strength }

    // Where the TV should be: a wide box across the middle of the screen.
    private let box = CGRect(x: 0.06, y: 0.26, width: 0.88, height: 0.3)

    var body: some View {
        GeometryReader { geo in
            ZStack {
                Color.black
                CameraPreview(session: sampler.session)
                    .frame(width: geo.size.width, height: geo.size.height)
                    .opacity(0.8)
                // Darken everything outside the box, so it's clear what's being read.
                Rectangle()
                    .fill(.black.opacity(0.55))
                    .mask {
                        Rectangle()
                            .overlay {
                                RoundedRectangle(cornerRadius: 10)
                                    .frame(width: box.width * geo.size.width, height: box.height * geo.size.height)
                                    .position(x: box.midX * geo.size.width, y: box.midY * geo.size.height)
                                    .blendMode(.destinationOut)
                            }
                            .compositingGroup()
                    }
                RoundedRectangle(cornerRadius: 10)
                    .stroke(.white, lineWidth: 2)
                    .frame(width: box.width * geo.size.width, height: box.height * geo.size.height)
                    .position(x: box.midX * geo.size.width, y: box.midY * geo.size.height)

                VStack(spacing: 12) {
                    Text("Fit the TV screen inside the box")
                        .font(.system(size: 15, weight: .medium))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 16)
                        .frame(height: 38)
                        .liquidGlass(in: Capsule())
                        .padding(.top, 62)
                    Spacer()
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
            .onAppear {
                sampler.viewSize = geo.size   // the whole screen: the preview and the box share it
                sampler.box = box
            }
        }
        .ignoresSafeArea()
        .environment(\.colorScheme, .dark)
        .onChange(of: intensity) { _, value in sampler.intensity = value }
        .onChange(of: zoom) { _, value in sampler.zoom(value) }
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
                    .liquidGlass(in: Capsule())
                    .animation(.easeOut(duration: 0.15), value: reading?.r)
                }
            }
        }
    }

    // Zoom or colour strength, on one tape: tap a name to switch what the tape changes.
    private var controls: some View {
        VStack(spacing: 2) {
            HStack(spacing: 8) {
                dialChip("Zoom", .zoom)
                dialChip("Colour strength", .strength)
                Spacer()
            }
            if dial == .zoom {
                TapeDial(value: zoom * 10, range: 10...50, spacing: 10, accent: Color(hex: 0x5AC8FA),
                         label: { "\($0 / 10)×" }, readout: String(format: "%.1f", zoom), unit: "zoom",
                         step: { zoom = min(5, max(1, ((zoom * 10).rounded() + Double($0)) / 10)) })
            } else {
                TapeDial(value: intensity * 100, range: 0...100, spacing: 9, accent: Theme.amber,
                         readout: String(Int((intensity * 100).rounded())), unit: "%",
                         step: { intensity = min(1, max(0, ((intensity * 100).rounded() + Double($0)) / 100)) })
            }
        }
        .padding(.horizontal, 12)
        .padding(.top, 12)
        .card(28)
    }

    private func dialChip(_ title: String, _ which: Dial) -> some View {
        Button {
            haptic()
            dial = which
        } label: {
            Text(title)
                .font(.system(size: 13, weight: dial == which ? .semibold : .regular))
                .foregroundStyle(.white.opacity(dial == which ? 1 : 0.65))
                .padding(.horizontal, 12)
                .frame(height: 30)
                .background(Capsule().fill(.white.opacity(dial == which ? 0.18 : 0)))
        }
        .buttonStyle(Pressable())
    }
}

// How much of the screen each colour covers, as one bar with the names and percentages under it.
struct ColourShares: View {
    let shares: [Share]

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Colours on screen").font(.footnote).foregroundStyle(.white.opacity(0.85))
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
            .frame(height: 14)
            FlowRow(shares: shares)
        }
        .padding(14)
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
