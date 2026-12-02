import SwiftUI
import UIKit

// The remote: in the Apple TV Remote style. A big touch surface (tap the middle for OK, tap an edge or
// swipe to move), then round buttons, with your apps above.
@MainActor
struct RemoteView: View {
    @EnvironmentObject private var tv: Bravia
    @Environment(\.scenePhase) private var phase
    @State private var showSetup = false
    @State private var showKeyboard = false

    var body: some View {
        ZStack {
            LinearGradient(colors: [Color(white: 0.10), .black], startPoint: .top, endPoint: .bottom)
                .ignoresSafeArea()
            VStack(spacing: 20) {
                header
                if case .failed(let text) = tv.state {
                    Text(text)
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                        .frame(maxWidth: .infinity)
                }
                if !tv.apps.isEmpty { appsRow }
                Clickpad { tv.press($0) }
                    .aspectRatio(1, contentMode: .fit)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                buttons
            }
            .padding(.horizontal, 22)
            .padding(.top, 8)
            .padding(.bottom, 14)
        }
        .sheet(isPresented: $showSetup) {
            SetupView().environmentObject(tv)
        }
        .sheet(isPresented: $showKeyboard) {
            KeyboardView()
                .environmentObject(tv)
                .presentationDetents([.height(210)])
        }
        .task {
            LocalNetwork.askPermission()
            await tv.connect()
            if !tv.isSetUp { showSetup = true }
        }
        .onChange(of: phase) { _, now in
            if now == .active { Task { await tv.connect() } }
            if now == .background { tv.disconnect() }
        }
    }

    private var header: some View {
        HStack {
            Button { showSetup = true } label: {
                HStack(spacing: 8) {
                    Circle().fill(dotColor).frame(width: 8, height: 8)
                    Text(statusText).font(.subheadline.weight(.semibold))
                    Image(systemName: "chevron.down")
                        .font(.caption2.weight(.bold))
                        .foregroundStyle(.secondary)
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 9)
                .background(.ultraThinMaterial, in: Capsule())
            }
            .buttonStyle(.plain)
            Spacer()
            RoundButton(symbol: "power", size: 46, tint: tv.state == .on ? .red : .white) { tv.power() }
        }
    }

    private var statusText: String {
        switch tv.state {
        case .on: return "Sony TV"
        case .standby: return "Sony TV · Standby"
        case .connecting: return "Connecting…"
        case .needsSetup: return "Set up your TV"
        case .failed: return "Not connected"
        }
    }

    private var dotColor: Color {
        switch tv.state {
        case .on: return .green
        case .standby: return .orange
        case .connecting: return .yellow
        case .needsSetup, .failed: return .red
        }
    }

    private var appsRow: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 12) {
                ForEach(tv.apps) { app in
                    Button {
                        haptic()
                        tv.open(app)
                    } label: {
                        VStack(spacing: 6) {
                            AsyncImage(url: app.icon) { image in
                                image.resizable().scaledToFill()
                            } placeholder: {
                                Text(String(app.title.prefix(1)))
                                    .font(.title3.bold())
                                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                                    .background(Color(white: 0.18))
                            }
                            .frame(width: 96, height: 54)
                            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                            .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous)
                                .strokeBorder(Color.white.opacity(0.08)))
                            Text(app.title)
                                .font(.caption2)
                                .lineLimit(1)
                                .frame(width: 96)
                                .foregroundStyle(.secondary)
                        }
                    }
                    .buttonStyle(Pressable())
                }
            }
            .padding(.horizontal, 2)
        }
        .frame(height: 78)
    }

    // Like the Siri Remote: Back and Play/Pause, TV and Mute, the volume rocker, then typing (or Input) and settings.
    private var buttons: some View {
        HStack(alignment: .top, spacing: 18) {
            VStack(spacing: 22) {
                RoundButton(symbol: "chevron.left") { tv.press(.back) }
                RoundButton(symbol: "playpause.fill") { tv.playPause() }
            }
            VStack(spacing: 22) {
                RoundButton(symbol: "tv") { tv.press(.home) }
                RoundButton(symbol: "speaker.slash.fill") { tv.press(.mute) }
            }
            VolumeRocker(up: { tv.press(.volumeUp) }, down: { tv.press(.volumeDown) })
            VStack(spacing: 22) {
                if tv.canType {
                    RoundButton(symbol: "keyboard") { showKeyboard = true }
                } else {
                    RoundButton(symbol: "rectangle.on.rectangle") { tv.press(.input) }
                }
                RoundButton(symbol: "gearshape") { showSetup = true }
            }
        }
    }
}

// The touch surface. Tap the middle for OK, tap near an edge to move that way, or swipe: one step per
// 70 points, up to five.
@MainActor
struct Clickpad: View {
    let send: (RemoteKey) -> Void
    @State private var glow: CGPoint?
    @State private var pressed = false

    var body: some View {
        GeometryReader { geo in
            let size = geo.size
            ZStack {
                RoundedRectangle(cornerRadius: 36, style: .continuous)
                    .fill(LinearGradient(colors: [Color(white: 0.20), Color(white: 0.13)], startPoint: .top, endPoint: .bottom))
                    .overlay(RoundedRectangle(cornerRadius: 36, style: .continuous)
                        .strokeBorder(Color.white.opacity(0.08)))
                if let point = glow {
                    Circle()
                        .fill(RadialGradient(colors: [Color.white.opacity(0.18), .clear], center: .center,
                                             startRadius: 0, endRadius: 90))
                        .frame(width: 180, height: 180)
                        .position(point)
                        .allowsHitTesting(false)
                }
                chevron("chevron.up").position(x: size.width / 2, y: 26)
                chevron("chevron.down").position(x: size.width / 2, y: size.height - 26)
                chevron("chevron.left").position(x: 26, y: size.height / 2)
                chevron("chevron.right").position(x: size.width - 26, y: size.height / 2)
                Circle()
                    .fill(Color.white.opacity(pressed ? 0.35 : 0.14))
                    .frame(width: 10, height: 10)
            }
            .clipShape(RoundedRectangle(cornerRadius: 36, style: .continuous))
            .contentShape(RoundedRectangle(cornerRadius: 36, style: .continuous))
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { value in
                        glow = value.location
                        pressed = true
                    }
                    .onEnded { value in
                        pressed = false
                        withAnimation(.easeOut(duration: 0.35)) { glow = nil }
                        handle(value, in: size)
                    }
            )
        }
    }

    private func chevron(_ name: String) -> some View {
        Image(systemName: name)
            .font(.system(size: 15, weight: .bold))
            .foregroundStyle(Color.white.opacity(0.28))
    }

    private func handle(_ value: DragGesture.Value, in size: CGSize) {
        let dx = value.translation.width, dy = value.translation.height
        if (dx * dx + dy * dy).squareRoot() < 14 {
            let cx = value.location.x - size.width / 2, cy = value.location.y - size.height / 2
            if (cx * cx + cy * cy).squareRoot() < min(size.width, size.height) * 0.28 {
                fire(.ok, .medium)
            } else {
                fire(abs(cx) > abs(cy) ? (cx > 0 ? .right : .left) : (cy > 0 ? .down : .up))
            }
            return
        }
        let key: RemoteKey = abs(dx) > abs(dy) ? (dx > 0 ? .right : .left) : (dy > 0 ? .down : .up)
        let steps = max(1, min(5, Int(max(abs(dx), abs(dy)) / 70)))
        for _ in 0..<steps { fire(key) }
    }

    private func fire(_ key: RemoteKey, _ style: UIImpactFeedbackGenerator.FeedbackStyle = .light) {
        haptic(style)
        send(key)
    }
}

@MainActor
struct RoundButton: View {
    let symbol: String
    var size: CGFloat = 64
    var tint: Color = .white
    let action: () -> Void

    var body: some View {
        Button {
            haptic()
            action()
        } label: {
            Image(systemName: symbol)
                .font(.system(size: size * 0.34, weight: .semibold))
                .foregroundStyle(tint)
                .frame(width: size, height: size)
                .background(Circle().fill(Color(white: 0.17)))
                .overlay(Circle().strokeBorder(Color.white.opacity(0.08)))
        }
        .buttonStyle(Pressable())
    }
}

@MainActor
struct VolumeRocker: View {
    let up: () -> Void
    let down: () -> Void

    var body: some View {
        VStack(spacing: 0) {
            Button {
                haptic()
                up()
            } label: {
                Image(systemName: "plus").frame(width: 64, height: 74).contentShape(Rectangle())
            }
            Rectangle().fill(Color.white.opacity(0.08)).frame(width: 30, height: 1)
            Button {
                haptic()
                down()
            } label: {
                Image(systemName: "minus").frame(width: 64, height: 74).contentShape(Rectangle())
            }
        }
        .font(.system(size: 20, weight: .semibold))
        .foregroundStyle(.white)
        .buttonStyle(Pressable())
        .background(Capsule().fill(Color(white: 0.17)))
        .overlay(Capsule().strokeBorder(Color.white.opacity(0.08)))
    }
}

struct Pressable: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.92 : 1)
            .brightness(configuration.isPressed ? 0.08 : 0)
            .animation(.spring(response: 0.25, dampingFraction: 0.6), value: configuration.isPressed)
    }
}

@MainActor
func haptic(_ style: UIImpactFeedbackGenerator.FeedbackStyle = .light) {
    UIImpactFeedbackGenerator(style: style).impactOccurred()
}
