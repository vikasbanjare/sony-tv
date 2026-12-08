import SwiftUI
import UIKit

// Your smart lights, all in one place: find them on the Wi-Fi, switch them, pick one colour for all
// of them, or let them follow the TV.
@MainActor
struct LightsView: View {
    @StateObject private var bus = LightBus()
    @Environment(\.dismiss) private var dismiss
    @State private var pick = Color(red: 1, green: 0.55, blue: 0.2)
    @State private var brightness = 0.8
    @State private var syncing = false
    @State private var keyFor: Light?
    @State private var addingMi = false

    var body: some View {
        NavigationStack {
            List {
                Section {
                    Button {
                        haptic()
                        syncing = true
                    } label: {
                        Label("Sync with TV", systemImage: "camera.viewfinder")
                            .font(.headline)
                    }
                    .disabled(bus.lights.isEmpty)
                } footer: {
                    Text("Prop your iPhone up facing the TV. The camera reads the picture's colour and your lights follow it.")
                }

                Section {
                    if bus.lights.isEmpty {
                        Text(bus.scanning ? "Looking on your Wi-Fi…" : "No lights yet. Tap Scan.")
                            .foregroundStyle(.secondary)
                    }
                    ForEach(bus.lights) { light in
                        Group {
                            if light.needsKey {
                                HStack {
                                    lightLabel(light)
                                    Spacer()
                                    Button("Add key") { keyFor = light }.buttonStyle(.bordered)
                                }
                            } else {
                                Toggle(isOn: Binding(get: { light.on }, set: { bus.setPower(light, $0) })) {
                                    lightLabel(light)
                                }
                            }
                        }
                        .swipeActions {
                            Button("Forget", role: .destructive) { bus.forget(light) }
                            Button("Blink") { bus.blink(light) }.tint(.blue)
                            if light.kind == .mi {
                                Button("Key") { keyFor = light }.tint(.orange)
                            }
                        }
                    }
                    Button {
                        Task { await bus.scan() }
                    } label: {
                        HStack {
                            Label("Scan for lights", systemImage: "dot.radiowaves.left.and.right")
                            Spacer()
                            if bus.scanning { ProgressView() }
                        }
                    }
                    .disabled(bus.scanning)
                    Button {
                        addingMi = true
                    } label: {
                        Label("Add a Mi Home light", systemImage: "plus.circle")
                    }
                    if let message = bus.message {
                        Text(message).font(.footnote).foregroundStyle(.secondary)
                    }
                } header: {
                    Text("Lights")
                } footer: {
                    Text("Philips WiZ: in the WiZ app, Settings → Security → turn on \"Allow local communication\". "
                         + "Mi / Yeelight lamps: in the Yeelight (or Mi Home) app, open the lamp → Settings → turn on \"LAN Control\". "
                         + "Mi Home lights without that switch: tap Add key and paste the light's key from your Xiaomi account. "
                         + "Lights only work on the same Wi-Fi as this iPhone.")
                }

                if !bus.lights.isEmpty {
                    Section {
                        ForEach(bus.lights.filter { !$0.needsKey }) { light in
                            HStack {
                                Picker(light.name, selection: Binding(
                                    get: { light.follows?.rawValue ?? "auto" },
                                    set: { bus.setFollow(light, Follow(rawValue: $0)) })) {
                                    Text("Automatic (\(bus.follow(of: light).title))").tag("auto")
                                    ForEach(Follow.allCases) { follow in Text(follow.title).tag(follow.rawValue) }
                                }
                                Button {
                                    haptic()
                                    bus.blink(light)
                                } label: {
                                    Image(systemName: "light.beacon.max")
                                }
                                .buttonStyle(.borderless)
                            }
                        }
                    } header: {
                        Text("During Sync with TV")
                    } footer: {
                        Text("Choose what each light follows. \"Main colour\", \"2nd\" and \"3rd\" give each light one of the "
                             + "picture's biggest colours (a red, green and yellow scene: one light each). Top, left and so on follow "
                             + "that part of the screen. Tap the beacon to blink a light and see which one it is.")
                    }

                    Section("All lights") {
                        HStack {
                            Button("On") { haptic(); bus.setAllPower(true) }.buttonStyle(.bordered)
                            Button("Off") { haptic(); bus.setAllPower(false) }.buttonStyle(.bordered)
                            Spacer()
                            ColorPicker("Colour", selection: $pick, supportsOpacity: false).labelsHidden()
                        }
                        HStack {
                            Image(systemName: "sun.min")
                            Slider(value: $brightness, in: 0.1...1)
                            Image(systemName: "sun.max.fill")
                        }
                        .foregroundStyle(.secondary)
                    }
                }
            }
            .navigationTitle("Lights")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } }
            }
            .onChange(of: pick) { _, _ in sendPick() }
            .onChange(of: brightness) { _, _ in sendPick() }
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
    }

    private func lightLabel(_ light: Light) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(light.name)
            Text(detail(light))
                .font(.caption)
                .foregroundStyle(.secondary)
        }
    }

    private func detail(_ light: Light) -> String {
        var parts = [light.brand, light.ip]
        if let did = light.deviceID { parts.append("ID \(did)") }
        if light.needsKey { parts.append("needs its key") }
        return parts.joined(separator: " · ")
    }

    private func sendPick() {
        let c = UIColor(pick)
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        c.getRed(&r, green: &g, blue: &b, alpha: &a)
        bus.setColor(r: Double(r), g: Double(g), b: Double(b), brightness: brightness, live: true)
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

                VStack(spacing: 14) {
                    Text("Fit the TV screen inside the box")
                        .font(.headline)
                        .foregroundStyle(.white)
                        .padding(.top, 64)
                    Spacer()
                    ColourShares(shares: sampler.shares)
                    lightChips
                    if sampler.denied {
                        Text("Camera access is off. Turn it on in Settings → TV Remote → Camera.")
                            .font(.footnote)
                            .foregroundStyle(.white)
                    }
                    slider("Zoom (if the TV is small or far away)", value: $zoom, range: 1...5)
                    slider("Colour strength", value: $intensity, range: 0...1)
                    Button {
                        haptic()
                        dismiss()
                    } label: {
                        Text("Stop")
                            .font(.headline)
                            .foregroundStyle(.black)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 16)
                            .background(Capsule().fill(.white))
                    }
                    .padding(.bottom, 40)
                }
                .padding(.horizontal, 24)
            }
            .frame(width: geo.size.width, height: geo.size.height)
            .onAppear {
                sampler.viewSize = geo.size   // the whole screen: the preview and the box share it
                sampler.box = box
            }
        }
        .ignoresSafeArea()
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
                    .background(Capsule().fill(.black.opacity(0.45)))
                    .animation(.easeOut(duration: 0.15), value: reading?.r)
                }
            }
        }
    }

    private func slider(_ title: String, value: Binding<Double>, range: ClosedRange<Double>) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title).font(.footnote).foregroundStyle(.white.opacity(0.85))
            Slider(value: value, in: range).tint(.white)
        }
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
        .padding(12)
        .background(RoundedRectangle(cornerRadius: 16).fill(.black.opacity(0.45)))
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
