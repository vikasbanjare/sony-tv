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
                        Toggle(isOn: Binding(get: { light.on }, set: { bus.setPower(light, $0) })) {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(light.name)
                                Text("\(light.brand) · \(light.ip)").font(.caption).foregroundStyle(.secondary)
                            }
                        }
                        .swipeActions {
                            Button("Forget", role: .destructive) { bus.forget(light) }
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
                    if let message = bus.message {
                        Text(message).font(.footnote).foregroundStyle(.secondary)
                    }
                } header: {
                    Text("Lights")
                } footer: {
                    Text("Philips WiZ: in the WiZ app, Settings → Security → turn on \"Allow local communication\". "
                         + "Mi / Yeelight lamps: in the Yeelight (or Mi Home) app, open the lamp → Settings → turn on \"LAN Control\". "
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
        }
    }

    private func sendPick() {
        let c = UIColor(pick)
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        c.getRed(&r, green: &g, blue: &b, alpha: &a)
        bus.setColor(r: Double(r), g: Double(g), b: Double(b), brightness: brightness, live: true)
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
