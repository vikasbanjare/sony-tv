import SwiftUI
import UIKit

// The remote, in the Apple TV Remote style: your apps on top, a big touch surface (swipe to move,
// keep your finger down to keep moving, tap the middle for OK), the playback row, then round buttons.
// Volume, seeking and the pad's edges repeat while you hold them.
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
            VStack(spacing: 16) {
                header
                if case .failed(let text) = tv.state {
                    Text(text)
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                        .frame(maxWidth: .infinity)
                }
                appsRow
                Clickpad { tv.press($0) }
                    .aspectRatio(1, contentMode: .fit)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                playbackRow
                buttons
            }
            .padding(.horizontal, 20)
            .padding(.top, 8)
            .padding(.bottom, 12)

            if let notice = tv.notice {
                VStack {
                    Spacer()
                    Text(notice)
                        .font(.footnote)
                        .multilineTextAlignment(.center)
                        .padding(.horizontal, 16)
                        .padding(.vertical, 12)
                        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                        .padding(.horizontal, 24)
                        .padding(.bottom, 40)
                }
                .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
        .animation(.spring(response: 0.35, dampingFraction: 0.85), value: tv.notice)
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

    // Each app's real logo from the TV (its banner); until that has arrived, a tile in its brand colours.
    // One tap opens the app on the TV.
    private var appsRow: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 10) {
                ForEach(tv.apps) { app in
                    Button {
                        haptic(.medium)
                        tv.open(app)
                    } label: {
                        ZStack {
                            if let data = tv.logos[app.package], let image = UIImage(data: data) {
                                Image(uiImage: image)
                                    .resizable()
                                    .scaledToFill()
                            } else {
                                Color(hex: app.background)
                                Text(app.title)
                                    .font(.system(size: 15, weight: .heavy, design: .rounded))
                                    .lineLimit(1)
                                    .minimumScaleFactor(0.7)
                                    .foregroundStyle(Color(hex: app.foreground))
                                    .padding(.horizontal, 10)
                            }
                        }
                        .frame(width: 104, height: 58)
                        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous)
                            .strokeBorder(Color.white.opacity(0.12)))
                    }
                    .buttonStyle(Pressable())
                }
            }
            .padding(.horizontal, 2)
        }
        .frame(height: 60)
    }

    // Seek back, play/pause, seek forward. Hold a seek button to keep seeking.
    private var playbackRow: some View {
        HStack(spacing: 14) {
            RepeatButton(symbol: "backward.fill", width: 96) { tv.press(.rewind) }
            RoundButton(symbol: "playpause.fill", size: 58) { tv.playPause() }
            RepeatButton(symbol: "forward.fill", width: 96) { tv.press(.forward) }
        }
    }

    // Like the Siri Remote: Back and Mute, TV (home) and Input or typing, the volume rocker, then
    // Options and settings.
    private var buttons: some View {
        HStack(alignment: .top, spacing: 18) {
            VStack(spacing: 18) {
                RoundButton(symbol: "chevron.left") { tv.press(.back) }
                RoundButton(symbol: "speaker.slash.fill") { tv.press(.mute) }
            }
            VStack(spacing: 18) {
                RoundButton(symbol: "tv") { tv.press(.home) }
                if tv.canType {
                    RoundButton(symbol: "keyboard") { showKeyboard = true }
                } else {
                    RoundButton(symbol: "rectangle.on.rectangle") { tv.press(.input) }
                }
            }
            VolumeRocker(up: { tv.press(.volumeUp) }, down: { tv.press(.volumeDown) })
            VStack(spacing: 18) {
                RoundButton(symbol: "ellipsis") { tv.press(.options) }
                RoundButton(symbol: "gearshape") { showSetup = true }
            }
        }
    }
}

// The touch surface.
//   Swipe: the first move goes as soon as the finger starts moving (so short flicks always count), in
//   the direction it started; then one more step for every 48 points along that same direction, so a
//   long swipe goes further and can come back. Locking the direction stops a thumb's natural curve on
//   a sideways swipe from turning into up or down.
//   Tap: the middle is OK; near an edge moves that way.
//   Hold an edge: keeps moving that way until you let go.
@MainActor
struct Clickpad: View {
    let send: (RemoteKey) -> Void
    @State private var glow: CGPoint?
    @State private var anchor: CGPoint?
    @State private var moved = false
    @State private var held = false
    @State private var repeater: Task<Void, Never>?
    @State private var lock: Lock?

    private enum Lock { case sideways, upDown }
    private let step: CGFloat = 48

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
                    .fill(Color.white.opacity(glow != nil ? 0.35 : 0.14))
                    .frame(width: 10, height: 10)
            }
            .clipShape(RoundedRectangle(cornerRadius: 36, style: .continuous))
            .contentShape(RoundedRectangle(cornerRadius: 36, style: .continuous))
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { value in changed(value, in: size) }
                    .onEnded { value in ended(value, in: size) }
            )
        }
    }

    private func chevron(_ name: String) -> some View {
        Image(systemName: name)
            .font(.system(size: 15, weight: .bold))
            .foregroundStyle(Color.white.opacity(0.28))
    }

    private func changed(_ value: DragGesture.Value, in size: CGSize) {
        glow = value.location
        if anchor == nil {
            anchor = value.startLocation
            moved = false
            held = false
            lock = nil
            if let key = edgeKey(at: value.startLocation, in: size) { startRepeat(key) }
        }
        let t = value.translation
        if !moved {
            guard hypot(t.width, t.height) > 14 else { return }
            moved = true
            stopRepeat()
            let sideways = abs(t.width) >= abs(t.height)
            lock = sideways ? .sideways : .upDown
            stepOnce(sideways ? (t.width > 0 ? .right : .left) : (t.height > 0 ? .down : .up))
            anchor = value.location
            return
        }
        guard let lock, var at = anchor else { return }
        switch lock {
        case .sideways:
            let dx = value.location.x - at.x
            if abs(dx) >= step {
                stepOnce(dx > 0 ? .right : .left)
                at.x += dx > 0 ? step : -step
            }
        case .upDown:
            let dy = value.location.y - at.y
            if abs(dy) >= step {
                stepOnce(dy > 0 ? .down : .up)
                at.y += dy > 0 ? step : -step
            }
        }
        anchor = at
    }

    private func ended(_ value: DragGesture.Value, in size: CGSize) {
        stopRepeat()
        let wasTap = !moved && !held
        anchor = nil
        moved = false
        held = false
        lock = nil
        withAnimation(.easeOut(duration: 0.35)) { glow = nil }
        guard wasTap else { return }
        if let key = edgeKey(at: value.location, in: size) {
            stepOnce(key)
        } else {
            haptic(.medium)
            send(.ok)
        }
    }

    // Which way a touch at this point means, or nil for the middle (OK).
    private func edgeKey(at point: CGPoint, in size: CGSize) -> RemoteKey? {
        let cx = point.x - size.width / 2, cy = point.y - size.height / 2
        if hypot(cx, cy) < min(size.width, size.height) * 0.28 { return nil }
        return abs(cx) > abs(cy) ? (cx > 0 ? .right : .left) : (cy > 0 ? .down : .up)
    }

    private func stepOnce(_ key: RemoteKey) {
        tick()
        send(key)
    }

    private func startRepeat(_ key: RemoteKey) {
        stopRepeat()
        repeater = Task { @MainActor in
            try? await Task.sleep(nanoseconds: 420_000_000)
            while !Task.isCancelled {
                held = true
                stepOnce(key)
                try? await Task.sleep(nanoseconds: 110_000_000)
            }
        }
    }

    private func stopRepeat() {
        repeater?.cancel()
        repeater = nil
    }
}

// A button that presses once on touch, then keeps pressing while held (volume, seeking).
@MainActor
struct RepeatButton: View {
    let symbol: String
    var width: CGFloat = 64
    var height: CGFloat = 52
    var background = true
    let action: () -> Void

    @State private var down = false
    @State private var repeater: Task<Void, Never>?

    var body: some View {
        Image(systemName: symbol)
            .font(.system(size: 20, weight: .semibold))
            .foregroundStyle(.white)
            .frame(width: width, height: height)
            .background(Capsule().fill(background ? Color(white: down ? 0.26 : 0.17) : Color.white.opacity(down ? 0.08 : 0)))
            .overlay(Capsule().strokeBorder(Color.white.opacity(background ? 0.08 : 0)))
            .contentShape(Capsule())
            .scaleEffect(down ? 0.94 : 1)
            .animation(.spring(response: 0.22, dampingFraction: 0.6), value: down)
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { _ in
                        guard !down else { return }
                        down = true
                        haptic()
                        action()
                        repeater = Task { @MainActor in
                            try? await Task.sleep(nanoseconds: 420_000_000)
                            while !Task.isCancelled {
                                tick()
                                action()
                                try? await Task.sleep(nanoseconds: 120_000_000)
                            }
                        }
                    }
                    .onEnded { _ in
                        down = false
                        repeater?.cancel()
                        repeater = nil
                    }
            )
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

// The tall volume rocker. Hold + or − to keep changing the volume.
@MainActor
struct VolumeRocker: View {
    let up: () -> Void
    let down: () -> Void

    var body: some View {
        VStack(spacing: 0) {
            RepeatButton(symbol: "plus", width: 64, height: 72, background: false, action: up)
            Rectangle().fill(Color.white.opacity(0.08)).frame(width: 30, height: 1)
            RepeatButton(symbol: "minus", width: 64, height: 72, background: false, action: down)
        }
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

extension Color {
    init(hex: UInt32) {
        self.init(red: Double((hex >> 16) & 0xFF) / 255, green: Double((hex >> 8) & 0xFF) / 255,
                  blue: Double(hex & 0xFF) / 255)
    }
}

@MainActor
func haptic(_ style: UIImpactFeedbackGenerator.FeedbackStyle = .light) {
    UIImpactFeedbackGenerator(style: style).impactOccurred()
}

// A light click for each step while swiping or holding.
@MainActor
func tick() {
    UISelectionFeedbackGenerator().selectionChanged()
}
