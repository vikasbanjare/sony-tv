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

// Full screen while the lights follow the TV: what the camera sees, the colour it's sending, and Stop.
@MainActor
struct SyncView: View {
    @ObservedObject var bus: LightBus
    @StateObject private var sampler = ColorSampler()
    @Environment(\.dismiss) private var dismiss
    @State private var intensity = 0.6

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            CameraPreview(session: sampler.session)
                .ignoresSafeArea()
                .opacity(0.55)
            VStack(spacing: 18) {
                Text("Point the camera at the TV")
                    .font(.headline)
                    .foregroundStyle(.white)
                    .padding(.top, 24)
                Spacer()
                Circle()
                    .fill(sampler.color)
                    .frame(width: 120, height: 120)
                    .shadow(color: sampler.color.opacity(0.9), radius: 40)
                    .overlay(Circle().stroke(.white.opacity(0.6), lineWidth: 2))
                    .animation(.easeOut(duration: 0.15), value: sampler.color)
                if sampler.denied {
                    Text("Camera access is off. Turn it on in Settings → TV Remote → Camera.")
                        .font(.footnote)
                        .foregroundStyle(.white)
                        .multilineTextAlignment(.center)
                }
                Spacer()
                VStack(alignment: .leading, spacing: 6) {
                    Text("Colour strength").font(.footnote).foregroundStyle(.white.opacity(0.8))
                    Slider(value: $intensity, in: 0...1)
                        .tint(.white)
                }
                .padding(.horizontal, 28)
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
                .padding(.horizontal, 28)
                .padding(.bottom, 20)
            }
        }
        .onChange(of: intensity) { _, value in sampler.intensity = value }
        .onAppear {
            UIApplication.shared.isIdleTimerDisabled = true
            sampler.intensity = intensity
            sampler.onColor = { [weak bus] r, g, b, v in
                bus?.setColor(r: r, g: g, b: b, brightness: v, live: true)
            }
            bus.startLive()
            sampler.start()
        }
        .onDisappear {
            UIApplication.shared.isIdleTimerDisabled = false
            sampler.onColor = nil
            sampler.stop()
            bus.stopLive()
        }
    }
}
