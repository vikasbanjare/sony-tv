import SwiftUI
import UIKit

// The remote: graphite (or porcelain) page, flat cards with hairline edges, thin icons, big thin
// numerals and one warm orange for what's live.
//   Top to bottom: title, status, Lights and Power; the volume card with its rotary dial; your apps;
//   the touch pad with OK in the middle and the playback bar at its foot; Back, Home, Mute and More.
@MainActor
struct RemoteView: View {
    @EnvironmentObject private var tv: Bravia
    @Environment(\.scenePhase) private var phase
    @Environment(\.colorScheme) private var scheme
    @State private var showSetup = false
    @State private var showKeyboard = false
    @State private var showLights = false

    var body: some View {
        ZStack {
            Backdrop()
            VStack(spacing: 14) {
                header
                if case .failed(let text) = tv.state {
                    Text(text)
                        .font(.footnote)
                        .foregroundStyle(Theme.soft(scheme))
                        .multilineTextAlignment(.center)
                        .frame(maxWidth: .infinity)
                }
                VolumeCard(volume: tv.volume, muted: tv.muted, step: { tv.stepVolume($0) })
                appsRow
                Clickpad { tv.press($0) }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .overlay(alignment: .bottom) { playbackPill.padding(.bottom, 16) }
                buttonRow
            }
            .padding(.horizontal, 20)
            .padding(.top, 4)
            .padding(.bottom, 8)

            if let notice = tv.notice {
                VStack {
                    Spacer()
                    Text(notice)
                        .font(.footnote)
                        .foregroundStyle(Theme.ink(scheme))
                        .multilineTextAlignment(.center)
                        .padding(.horizontal, 16)
                        .padding(.vertical, 12)
                        .card(18)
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
        .sheet(isPresented: $showLights) {
            LightsView()
                .presentationDragIndicator(.visible)
                .presentationCornerRadius(38)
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
        HStack(alignment: .bottom, spacing: 10) {
            VStack(alignment: .leading, spacing: 4) {
                Caption("Living room")
                Text("Sony BRAVIA")
                    .font(.system(size: 30, weight: .semibold))
                    .tracking(-0.6)
                    .foregroundStyle(Theme.ink(scheme))
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
            }
            Spacer(minLength: 6)
            Button { showSetup = true } label: {
                HStack(spacing: 6) {
                    Circle().fill(dotColor).frame(width: 6, height: 6)
                    Text(statusText)
                        .font(.system(size: 13))
                        .foregroundStyle(Theme.soft(scheme))
                        .lineLimit(1)
                        .fixedSize()
                }
                .frame(height: 44)
                .contentShape(Rectangle())
            }
            .buttonStyle(Pressable())
            CircleButton(symbol: "lightbulb", size: 44) { showLights = true }
                .accessibilityLabel("Lights")
            CircleButton(symbol: "power", size: 44, active: tv.state == .on) { tv.power() }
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
        case .on: return Theme.live
        case .standby: return .orange
        case .connecting: return .yellow
        case .needsSetup, .failed: return .red
        }
    }

    // Your apps: the app's own icon with its name under it. Tap to open on the TV.
    private var appsRow: some View {
        Group {
            if tv.apps.count <= 5 {
                HStack(spacing: 0) {
                    ForEach(tv.apps) { app in appButton(app).frame(maxWidth: .infinity) }
                }
            } else {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 18) {
                        ForEach(tv.apps) { app in appButton(app) }
                    }
                    .padding(.horizontal, 4)
                }
            }
        }
        .padding(.vertical, 2)
    }

    private func appButton(_ app: TVApp) -> some View {
        Button {
            haptic(.medium)
            tv.open(app)
        } label: {
            VStack(spacing: 6) {
                AppIcon(app: app, data: tv.logos[app.package], size: 54)
                Text(app.title)
                    .font(.system(size: 11))
                    .foregroundStyle(Theme.soft(scheme))
                    .lineLimit(1)
            }
            .frame(width: 64)
        }
        .buttonStyle(Pressable())
    }

    // Seek back (hold to keep going), play/pause in a dark circle, seek forward, floating over the
    // bottom edge of the touch pad.
    private var playbackPill: some View {
        HStack(spacing: 6) {
            RepeatButton(symbol: "backward.fill", width: 58, height: 48) { tv.press(.rewind) }
            Button {
                haptic(.medium)
                tv.playPause()
            } label: {
                Image(systemName: "playpause.fill")
                    .font(.system(size: 16, weight: .medium))
                    .foregroundStyle(Theme.page(scheme))
                    .frame(width: 48, height: 48)
                    .background(Circle().fill(Theme.ink(scheme)))
            }
            .buttonStyle(Pressable())
            RepeatButton(symbol: "forward.fill", width: 58, height: 48) { tv.press(.forward) }
        }
        .padding(5)
        .raised(29)
    }

    // Back, Home, Mute, and More (Input, the TV's Options menu, typing, settings).
    private var buttonRow: some View {
        HStack(spacing: 0) {
            CircleButton(symbol: "chevron.left", size: 58) { tv.press(.back) }.frame(maxWidth: .infinity)
            CircleButton(symbol: "house", size: 58) { tv.press(.home) }.frame(maxWidth: .infinity)
            CircleButton(symbol: tv.muted ? "speaker.slash.fill" : "speaker.slash", size: 58, lit: tv.muted) { tv.press(.mute) }
                .frame(maxWidth: .infinity)
            Menu {
                Button { tv.press(.input) } label: { Label("Input", systemImage: "rectangle.on.rectangle") }
                Button { tv.press(.options) } label: { Label("TV Options", systemImage: "slider.horizontal.3") }
                if tv.canType {
                    Button { showKeyboard = true } label: { Label("Type on TV", systemImage: "keyboard") }
                }
                Button { showLights = true } label: { Label("Lights", systemImage: "lightbulb.2") }
                Button { showSetup = true } label: { Label("Remote Settings", systemImage: "gearshape") }
            } label: {
                Image(systemName: "ellipsis")
                    .font(.system(size: 20, weight: .regular))
                    .foregroundStyle(Theme.ink(scheme))
                    .frame(width: 58, height: 58)
                    .card(29)
            }
            .frame(maxWidth: .infinity)
        }
    }
}

// The volume card: VOLUME, the level in big thin numerals, − and + (hold to keep going), and a
// rotary dial. Drag on the dial: up or right turns it up, down or left turns it down.
@MainActor
struct VolumeCard: View {
    let volume: Int?
    let muted: Bool
    let step: (Int) -> Void

    @Environment(\.colorScheme) private var scheme

    var body: some View {
        HStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 0) {
                Caption(muted ? "Muted" : "Volume")
                Text(volume.map { String($0) } ?? "--")
                    .font(.system(size: 64, weight: .thin).monospacedDigit())
                    .tracking(-2)
                    .foregroundStyle(Theme.ink(scheme).opacity(muted ? 0.4 : 1))
                    .contentTransition(.numericText())
                    .animation(.easeOut(duration: 0.15), value: volume)
                    .padding(.top, 6)
                    .padding(.bottom, 8)
                HStack(spacing: 8) {
                    RepeatButton(symbol: "minus", width: 36, height: 36, circle: true) { step(-1) }
                    RepeatButton(symbol: "plus", width: 36, height: 36, circle: true) { step(1) }
                }
            }
            Spacer(minLength: 0)
            Knob(value: volume.map { Double($0) / 100 }, steps: 100, dimmed: muted, step: step)
        }
        .padding(.leading, 22)
        .padding(.trailing, 10)
        .padding(.vertical, 10)
        .card()
    }
}

// The touch pad: a plain card with a fine grid of dots; the dots under your finger glow orange and
// fade when you let go.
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
    @State private var focus: CGPoint?
    @State private var touching = false
    @State private var releasedAt = Date.distantPast
    @State private var fading = false
    @State private var anchor: CGPoint?
    @State private var moved = false
    @State private var held = false
    @State private var repeater: Task<Void, Never>?
    @State private var lock: Lock?

    private enum Lock { case sideways, upDown }
    private let step: CGFloat = 48
    private let spacing: CGFloat = 18

    private var dotColour: Color { Theme.ink(scheme).opacity(scheme == .dark ? 0.2 : 0.16) }

    var body: some View {
        GeometryReader { geo in
            let size = geo.size
            let shape = RoundedRectangle(cornerRadius: Theme.radius, style: .continuous)
            ZStack {
                TimelineView(.animation(minimumInterval: 1.0 / 60, paused: !(touching || fading))) { timeline in
                    Canvas { context, area in
                        let strength = touching ? 1 : max(0, 1 - timeline.date.timeIntervalSince(releasedAt) / 0.45)
                        let columns = max(1, Int(area.width / spacing))
                        let rows = max(1, Int(area.height / spacing))
                        let left = (area.width - CGFloat(columns - 1) * spacing) / 2
                        let top = (area.height - CGFloat(rows - 1) * spacing) / 2
                        // A soft warm light under the finger.
                        if let focus, strength > 0 {
                            context.fill(Path(ellipseIn: CGRect(x: focus.x - 110, y: focus.y - 110, width: 220, height: 220)),
                                         with: .radialGradient(Gradient(colors: [Theme.accent.opacity(0.26 * strength),
                                                                                 Theme.accent.opacity(0)]),
                                                               center: focus, startRadius: 0, endRadius: 110))
                        }
                        for row in 0..<rows {
                            for column in 0..<columns {
                                let p = CGPoint(x: left + CGFloat(column) * spacing, y: top + CGFloat(row) * spacing)
                                var radius: CGFloat = 1
                                var colour = dotColour
                                if let focus, strength > 0 {
                                    let k = max(0, 1 - hypot(p.x - focus.x, p.y - focus.y) / 90) * strength
                                    if k > 0 {
                                        radius = 1 + 1.4 * k
                                        colour = Theme.accent.opacity(0.35 + 0.65 * k)
                                    }
                                }
                                context.fill(Path(ellipseIn: CGRect(x: p.x - radius, y: p.y - radius, width: radius * 2, height: radius * 2)),
                                             with: .color(colour))
                            }
                        }
                    }
                }
                // OK, in the middle.
                Text("OK")
                    .font(.system(size: 12, weight: .medium))
                    .tracking(1.4)
                    .foregroundStyle(Theme.soft(scheme))
                    .frame(width: 84, height: 84)
                    .raised(42)
                    .position(x: size.width / 2, y: size.height * 0.44)
                    .allowsHitTesting(false)
            }
            .clipShape(shape)
            .card(Theme.radius)
            .contentShape(shape)
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { value in changed(value, in: size) }
                    .onEnded { value in ended(value, in: size) }
            )
        }
    }

    private func changed(_ value: DragGesture.Value, in size: CGSize) {
        focus = value.location
        touching = true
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
        touching = false
        releasedAt = Date()
        fading = true
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 500_000_000)
            if !touching { fading = false }
        }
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

// A thin icon that presses once on touch, then keeps pressing while held (volume, seeking).
// "circle" puts it in a small white circle (the volume card's − and +).
@MainActor
struct RepeatButton: View {
    let symbol: String
    var width: CGFloat = 64
    var height: CGFloat = 52
    var circle = false
    let action: () -> Void

    @Environment(\.colorScheme) private var scheme
    @State private var down = false
    @State private var repeater: Task<Void, Never>?

    var body: some View {
        Image(systemName: symbol)
            .font(.system(size: circle ? 14 : 16, weight: circle ? .regular : .medium))
            .foregroundStyle(Theme.ink(scheme))
            .frame(width: width, height: height)
            .background {
                if circle {
                    Circle().fill(Theme.raised(scheme))
                        .overlay(Circle().strokeBorder(Theme.hairline(scheme), lineWidth: 0.5))
                }
            }
            .contentShape(Rectangle())
            .scaleEffect(down ? 0.9 : 1)
            .opacity(down ? 0.6 : 1)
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

// A thin line icon in a white circle, as in the references. "lit" fills it lime (Mute on); "active"
// colours the icon green (power while the TV is on).
@MainActor
struct CircleButton: View {
    let symbol: String
    var size: CGFloat = 54
    var lit = false
    var active = false
    let action: () -> Void

    @Environment(\.colorScheme) private var scheme

    var body: some View {
        Button {
            haptic()
            action()
        } label: {
            Image(systemName: symbol)
                .font(.system(size: size * 0.36, weight: .regular))
                .foregroundStyle(lit ? Color.white : (active ? Theme.accent : Theme.ink(scheme)))
                .frame(width: size, height: size)
                .card(size / 2, fill: lit ? Theme.accent : nil)
        }
        .buttonStyle(Pressable())
    }
}

struct Pressable: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.93 : 1)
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

// An app's icon with rounded corners like an iPhone icon. Square icons fill it; a wide TV banner
// (older home screens) sits centred on the app's colour; with nothing yet, the app's initial.
@MainActor
struct AppIcon: View {
    let app: TVApp
    let data: Data?
    var size: CGFloat = 60

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: size * 0.25, style: .continuous)
        ZStack {
            Color(hex: app.background)
            if let data, let image = UIImage(data: data) {
                if abs(image.size.width - image.size.height) < 2 {
                    Image(uiImage: image).resizable().scaledToFill()
                } else {
                    Image(uiImage: image).resizable().scaledToFit().padding(size * 0.06)
                }
            } else {
                Text(String(app.title.prefix(1)))
                    .font(.system(size: size * 0.45, weight: .black, design: .rounded))
                    .foregroundStyle(Color(hex: app.foreground))
            }
        }
        .frame(width: size, height: size)
        .clipShape(shape)
        .overlay(shape.strokeBorder(Color.black.opacity(0.06), lineWidth: 0.5))
    }
}
