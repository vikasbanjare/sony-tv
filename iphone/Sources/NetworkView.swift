import SwiftUI

extension Notification.Name {
    static let useTV = Notification.Name("useTV")       // object: the TV's address
    static let showTab = Notification.Name("showTab")   // object: "remote", "lights" or "mac"
}

// "This Wi-Fi": every device found, the ones this app controls first (with their controls), then the rest.
struct NetworkView: View {
    @ObservedObject var bus: LightBus
    @StateObject private var net = NetworkScan()
    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var scheme

    private var controllable: [NetDevice] { net.devices.filter { $0.kind.controllable } }
    private var others: [NetDevice] { net.devices.filter { !$0.kind.controllable } }

    var body: some View {
        ZStack {
            DotPage()
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    header
                    if net.scanning { ProgressView(value: net.progress).tint(Look.green(scheme)) }
                    if !controllable.isEmpty {
                        section("You can control", controllable)
                    }
                    if !others.isEmpty {
                        section("Also on this Wi-Fi", others)
                        Text("These are seen but don't allow control over local Wi-Fi yet (many only work through their maker's cloud app).")
                            .font(.system(size: 12))
                            .foregroundStyle(Look.mute(scheme))
                    }
                    if !net.scanning && net.devices.isEmpty {
                        Caption("Nothing answered. Check this iPhone is on Wi-Fi and Local Network is on for TV Remote "
                                + "(Settings → Privacy & Security → Local Network).")
                    }
                }
                .padding(.horizontal, 20)
                .padding(.top, 18)
                .padding(.bottom, 30)
            }
            .scrollIndicators(.hidden)
        }
        .task { await rescan() }
    }

    private func rescan() async {
        while bus.scanning { try? await Task.sleep(nanoseconds: 300_000_000) }   // one lamp scan at a time
        await bus.scan()
        await net.scan(lights: Dictionary(bus.lights.map { ($0.ip, $0.name) }, uniquingKeysWith: { a, _ in a }))
    }

    private var header: some View {
        HStack(alignment: .top, spacing: 10) {
            VStack(alignment: .leading, spacing: 4) {
                Text("This Wi-Fi")
                    .font(.system(size: 32, weight: .light))
                    .foregroundStyle(Look.ink(scheme))
                Text(subtitle).font(.system(size: 13)).foregroundStyle(Look.mute(scheme))
            }
            Spacer()
            SoftCircle(symbol: "arrow.clockwise", size: 44) { Task { await rescan() } }
                .disabled(net.scanning)
                .accessibilityLabel("Scan again")
            SoftCircle(symbol: "xmark", size: 44) { dismiss() }
                .accessibilityLabel("Close")
        }
    }

    private var subtitle: String {
        if net.scanning { return "Checking every address… \(Int(net.progress * 100))%" }
        let count = net.devices.count
        return "\(count) device\(count == 1 ? "" : "s")" + (net.network.map { " · \($0)" } ?? "")
    }

    private func section(_ title: String, _ list: [NetDevice]) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title).font(.system(size: 15, weight: .medium)).foregroundStyle(Look.ink(scheme))
            VStack(spacing: 0) {
                ForEach(Array(list.enumerated()), id: \.element.id) { index, device in
                    if index > 0 { Divider().padding(.leading, 54) }
                    row(device)
                }
            }
            .soft(24)
        }
    }

    private func row(_ device: NetDevice) -> some View {
        HStack(spacing: 12) {
            Image(systemName: device.kind.symbol)
                .font(.system(size: 17))
                .frame(width: 30)
                .foregroundStyle(device.kind.controllable ? Look.green(scheme) : Look.mute(scheme))
            VStack(alignment: .leading, spacing: 2) {
                Text(device.name ?? device.kind.title).font(.system(size: 15)).lineLimit(1)
                Text(device.name == nil ? device.ip : "\(device.kind.title) · \(device.ip)")
                    .font(.system(size: 12)).foregroundStyle(Look.mute(scheme)).lineLimit(1)
            }
            Spacer(minLength: 0)
            control(device)
        }
        .foregroundStyle(Look.ink(scheme))
        .padding(.horizontal, 14)
        .frame(minHeight: 58)
    }

    @ViewBuilder private func control(_ device: NetDevice) -> some View {
        switch device.kind {
        case .light:
            if let lamp = bus.lights.first(where: { $0.ip == device.ip }) {
                Toggle("", isOn: Binding(get: { lamp.on }, set: { bus.setPower(lamp, $0) }))
                    .labelsHidden()
                    .tint(Look.green(scheme))
            }
        case .tv:
            action("Use") {
                NotificationCenter.default.post(name: .useTV, object: device.ip)
                dismiss()
            }
        case .mac:
            action("Open") {
                NotificationCenter.default.post(name: .showTab, object: "mac")
                dismiss()
            }
        default:
            EmptyView()
        }
    }

    private func action(_ title: String, _ run: @escaping () -> Void) -> some View {
        Button(title) { haptic(); run() }
            .font(.system(size: 13, weight: .semibold))
            .foregroundStyle(Color.black.opacity(0.85))
            .padding(.horizontal, 14)
            .frame(height: 32)
            .background(Capsule().fill(Look.green(scheme)))
            .buttonStyle(.plain)
    }
}
