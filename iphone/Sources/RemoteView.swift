import SwiftUI
import UIKit

// The remote. Top to bottom: the TV and its status, the volume card (the TV's real volume in dot
// numbers, + and − that repeat while held), your apps, the touch pad, the playback row, and a row of
// buttons. Light or dark follows the iPhone.
@MainActor
struct RemoteView: View {
    @EnvironmentObject private var tv: Bravia
    @Environment(\.scenePhase) private var phase
    @Environment(\.colorScheme) private var scheme
    @State private var showSetup = false
    @State private var showKeyboard = false

    var body: some View {
        ZStack {
            Backdrop()
            VStack(spacing: 14) {
                header
                if case .failed(let text) = tv.state {
                    Text(text)
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                        .frame(maxWidth: .infinity)
                }
                VolumeCard(volume: tv.volume, muted: tv.muted,
                           up: { tv.press(.volumeUp) }, down: { tv.press(.volumeDown) })
                appsRow
                Clickpad { tv.press($0) }
                    .aspectRatio(1, contentMode: .fit)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                playbackRow
                buttonRow
            }
            .padding(.horizontal, 18)
            .padding(.top, 6)
            .padding(.bottom, 10)

            if let notice = tv.notice {
                VStack {
                    Spacer()
                    Text(notice)
                        .font(.footnote)
                        .foregroundStyle(Theme.ink(scheme))
                        .multilineTextAlignment(.center)
                        .padding(.horizontal, 16)
                        .padding(.vertical, 12)
                        .surface(18)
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
        HStack(alignment: .center, spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text("Living room")
                    .font(.footnote.weight(.medium))
                    .foregroundStyle(.secondary)
                Text("Sony BRAVIA")
                    .font(.system(size: 30, weight: .semibold))
                    .tracking(-0.4)
                    .foregroundStyle(Theme.ink(scheme))
            }
            Spacer()
            Button { showSetup = true } label: {
                HStack(spacing: 7) {
                    Circle().fill(dotColor).frame(width: 8, height: 8)
                        .shadow(color: dotColor.opacity(0.8), radius: 4)
                    Text(statusText)
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(Theme.ink(scheme))
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 8)
                .surface(20)
            }
            .buttonStyle(Pressable())
            RoundButton(symbol: "power", size: 44, tint: tv.state == .on ? Theme.neon : Color.secondary) { tv.power() }
        }
    }

    private var statusText: String {
        switch tv.state {
        case .on: return "On"
        case .standby: return "Standby"
        case .connecting: return "Connecting"
        case .needsSetup: return "Set up"
        case .failed: return "Offline"
        }
    }

    private var dotColor: Color {
        switch tv.state {
        case .on: return Theme.neon
        case .standby: return .orange
        case .connecting: return .yellow
        case .needsSetup, .failed: return .red
        }
    }

    // A glass dock of your apps, each as an iPhone-style rounded icon with its name. The icons are the
    // apps' own, sent by the TV. Tap to open on the TV.
    private var appsRow: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(alignment: .top, spacing: 14) {
                ForEach(tv.apps) { app in
                    Button {
                        haptic(.medium)
                        tv.open(app)
                    } label: {
                        VStack(spacing: 6) {
                            AppIcon(app: app, data: tv.logos[app.package])
                            Text(app.title)
                                .font(.caption2.weight(.medium))
                                .foregroundStyle(Theme.ink(scheme).opacity(0.75))
                                .lineLimit(1)
                                .frame(width: 66)
                        }
                    }
                    .buttonStyle(Pressable())
                }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 12)
        }
        .surface(28)
    }

    // Seek back, play/pause (the green pill), seek forward. Hold a seek button to keep seeking.
    private var playbackRow: some View {
        HStack(spacing: 12) {
            RepeatButton(symbol: "backward.fill", width: 92, height: 54) { tv.press(.rewind) }
            Button {
                haptic(.medium)
                tv.playPause()
            } label: {
                Image(systemName: "playpause.fill")
                    .font(.system(size: 20, weight: .bold))
                    .foregroundStyle(Color.black.opacity(0.85))
                    .frame(width: 110, height: 54)
                    .liquidGlass(in: Capsule(), interactive: true, tint: Theme.neon)
                    .shadow(color: Theme.neon.opacity(0.4), radius: 14, y: 4)
            }
            .buttonStyle(Pressable())
            RepeatButton(symbol: "forward.fill", width: 92, height: 54) { tv.press(.forward) }
        }
    }

    // Back, Home, Mute, Input (or typing), Options, Settings.
    private var buttonRow: some View {
        HStack(spacing: 0) {
            RoundButton(symbol: "chevron.left", size: 50) { tv.press(.back) }.frame(maxWidth: .infinity)
            RoundButton(symbol: "house.fill", size: 50) { tv.press(.home) }.frame(maxWidth: .infinity)
            RoundButton(symbol: tv.muted ? "speaker.slash.fill" : "speaker.fill", size: 50,
                        tint: tv.muted ? Theme.neon : nil) { tv.press(.mute) }.frame(maxWidth: .infinity)
            Group {
                if tv.canType {
                    RoundButton(symbol: "keyboard", size: 50) { showKeyboard = true }
                } else {
                    RoundButton(symbol: "rectangle.on.rectangle", size: 50) { tv.press(.input) }
                }
            }
            .frame(maxWidth: .infinity)
            RoundButton(symbol: "ellipsis", size: 50) { tv.press(.options) }.frame(maxWidth: .infinity)
            RoundButton(symbol: "gearshape", size: 50) { showSetup = true }.frame(maxWidth: .infinity)
        }
    }
}

// The volume card: the TV's volume in dot numbers on the green-to-orange glow, a dial underneath, and
// + / − that keep going while held. Muted, it fades to grey.
@MainActor
struct VolumeCard: View {
    let volume: Int?
    let muted: Bool
    let up: () -> Void
    let down: () -> Void

    var body: some View {
        HStack(alignment: .center, spacing: 12) {
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 6) {
                    Image(systemName: muted ? "speaker.slash.fill" : "speaker.wave.2.fill")
                        .font(.caption.weight(.semibold))
                    Text(muted ? "Muted" : "Volume")
                        .font(.subheadline.weight(.medium))
                }
                .foregroundStyle(.white.opacity(0.92))
                DotDigits(text: volume.map { String(format: "%02ld", $0) } ?? "--", dot: 6.5, gap: 3)
                Ruler(level: volume ?? 0)
                    .frame(height: 16)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            VStack(spacing: 10) {
                RepeatButton(symbol: "plus", width: 54, height: 54, glass: true, action: up)
                RepeatButton(symbol: "minus", width: 54, height: 54, glass: true, action: down)
            }
        }
        .padding(18)
        .frame(height: 140)
        .background(Glow().saturation(muted ? 0.1 : 1))
        // light catching the top of the glass, and a bright rim fading down the sides
        .overlay(LinearGradient(colors: [.white.opacity(0.38), .white.opacity(0)], startPoint: .top, endPoint: .center)
            .allowsHitTesting(false))
        .clipShape(RoundedRectangle(cornerRadius: 30, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 30, style: .continuous)
            .strokeBorder(LinearGradient(colors: [.white.opacity(0.85), .white.opacity(0.15)], startPoint: .top, endPoint: .bottom),
                          lineWidth: 1))
        .shadow(color: Color(hex: 0x7FBF3A).opacity(muted ? 0 : 0.35), radius: 22, y: 10)
        .animation(.easeOut(duration: 0.3), value: muted)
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
    @Environment(\.colorScheme) private var scheme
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
            let ink = Theme.ink(scheme)
            ZStack {
                Color.clear
                // a faint grid of dots, like the dot numbers
                Canvas { context, area in
                    var y: CGFloat = 14
                    while y < area.height {
                        var x: CGFloat = 14
                        while x < area.width {
                            context.fill(Path(ellipseIn: CGRect(x: x - 1, y: y - 1, width: 2, height: 2)),
                                         with: .color(ink.opacity(scheme == .dark ? 0.08 : 0.07)))
                            x += 18
                        }
                        y += 18
                    }
                }
                .allowsHitTesting(false)
                if let point = glow {
                    Circle()
                        .fill(RadialGradient(colors: [Theme.neon.opacity(0.45), Color(hex: 0xB9DE4C).opacity(0.18), .clear],
                                             center: .center, startRadius: 0, endRadius: 100))
                        .frame(width: 200, height: 200)
                        .position(point)
                        .allowsHitTesting(false)
                }
                chevron("chevron.up", ink).position(x: size.width / 2, y: 24)
                chevron("chevron.down", ink).position(x: size.width / 2, y: size.height - 24)
                chevron("chevron.left", ink).position(x: 24, y: size.height / 2)
                chevron("chevron.right", ink).position(x: size.width - 24, y: size.height / 2)
                Circle()
                    .fill(glow != nil ? Theme.neon : ink.opacity(0.16))
                    .frame(width: 10, height: 10)
            }
            .clipShape(RoundedRectangle(cornerRadius: 34, style: .continuous))
            .liquidGlass(in: RoundedRectangle(cornerRadius: 34, style: .continuous))
            .contentShape(RoundedRectangle(cornerRadius: 34, style: .continuous))
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { value in changed(value, in: size) }
                    .onEnded { value in ended(value, in: size) }
            )
        }
    }

    private func chevron(_ name: String, _ ink: Color) -> some View {
        Image(systemName: name)
            .font(.system(size: 14, weight: .bold))
            .foregroundStyle(ink.opacity(0.25))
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

// A button that presses once on touch, then keeps pressing while held (volume, seeking). "glass" is
// the see-through style used on the volume card.
@MainActor
struct RepeatButton: View {
    let symbol: String
    var width: CGFloat = 64
    var height: CGFloat = 52
    var glass = false
    let action: () -> Void

    @Environment(\.colorScheme) private var scheme
    @State private var down = false
    @State private var repeater: Task<Void, Never>?

    var body: some View {
        Image(systemName: symbol)
            .font(.system(size: 19, weight: .semibold))
            .foregroundStyle(glass ? Color.white : Theme.ink(scheme))
            .frame(width: width, height: height)
            .liquidGlass(in: Capsule(), interactive: true, tint: glass ? Color.white.opacity(0.12) : nil)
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
    var tint: Color? = nil
    let action: () -> Void

    @Environment(\.colorScheme) private var scheme

    var body: some View {
        Button {
            haptic()
            action()
        } label: {
            Image(systemName: symbol)
                .font(.system(size: size * 0.36, weight: .semibold))
                .foregroundStyle(tint ?? Theme.ink(scheme))
                .frame(width: size, height: size)
                .liquidGlass(in: Circle(), interactive: true)
        }
        .buttonStyle(Pressable())
    }
}

struct Pressable: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.92 : 1)
            .brightness(configuration.isPressed ? 0.04 : 0)
            .animation(.spring(response: 0.25, dampingFraction: 0.6), value: configuration.isPressed)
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

// An app's icon, rounded like an iPhone icon. Square icons fill it; a wide TV banner (older home
// screens) sits centred on the app's colour; with nothing yet, the app's initial on its colour.
@MainActor
struct AppIcon: View {
    let app: TVApp
    let data: Data?

    var body: some View {
        ZStack {
            Color(hex: app.background)
            if let data, let image = UIImage(data: data) {
                if abs(image.size.width - image.size.height) < 2 {
                    Image(uiImage: image).resizable().scaledToFill()
                } else {
                    Image(uiImage: image).resizable().scaledToFit().padding(4)
                }
            } else {
                Text(String(app.title.prefix(1)))
                    .font(.system(size: 26, weight: .black, design: .rounded))
                    .foregroundStyle(Color(hex: app.foreground))
            }
        }
        .frame(width: 60, height: 60)
        .clipShape(RoundedRectangle(cornerRadius: 15, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 15, style: .continuous)
            .strokeBorder(LinearGradient(colors: [.white.opacity(0.55), .white.opacity(0.05)], startPoint: .top, endPoint: .bottom),
                          lineWidth: 1))
        .shadow(color: .black.opacity(0.18), radius: 8, y: 4)
    }
}
