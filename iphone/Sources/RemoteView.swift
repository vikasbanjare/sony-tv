import SwiftUI
import UIKit

// The remote. Top to bottom: the TV and its status, the volume card (the TV's real volume in dot
// numbers over a row of dots; swipe across the card to change it), your apps in a glass dock, the
// touch pad (its dots light up under your finger), one playback bar, and four buttons.
// Light or dark follows the iPhone.
//
// The look keeps to one idea, dots: dot numbers, a dot slider, a pad of dots. Colour is saved for
// the volume card and the app icons; everything else is clear glass, with neon green only for
// what's live (the status light, the lit dots, Mute when on).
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
                VolumeCard(volume: tv.volume, muted: tv.muted, step: { tv.stepVolume($0) })
                appsRow
                Clickpad { tv.press($0) }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                playbackBar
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
            VStack(alignment: .leading, spacing: 1) {
                Text("LIVING ROOM")
                    .font(.caption2.weight(.semibold))
                    .tracking(1.2)
                    .foregroundStyle(.secondary)
                Text("Sony BRAVIA")
                    .font(.system(size: 30, weight: .semibold))
                    .tracking(-0.5)
                    .foregroundStyle(Theme.ink(scheme))
            }
            Spacer()
            Button { showSetup = true } label: {
                HStack(spacing: 7) {
                    Circle().fill(dotColor).frame(width: 7, height: 7)
                        .shadow(color: dotColor.opacity(0.9), radius: 4)
                    Text(statusText)
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(Theme.ink(scheme))
                }
                .padding(.horizontal, 12)
                .frame(height: 34)
                .liquidGlass(in: Capsule())
            }
            .buttonStyle(Pressable())
            RoundButton(symbol: "power", size: 42, tint: tv.state == .on ? Theme.neon : nil) { tv.power() }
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
            HStack(alignment: .top, spacing: 16) {
                ForEach(tv.apps) { app in
                    Button {
                        haptic(.medium)
                        tv.open(app)
                    } label: {
                        VStack(spacing: 6) {
                            AppIcon(app: app, data: tv.logos[app.package])
                            Text(app.title)
                                .font(.system(size: 11, weight: .medium))
                                .foregroundStyle(Theme.ink(scheme).opacity(0.7))
                                .lineLimit(1)
                                .frame(width: 64)
                        }
                    }
                    .buttonStyle(Pressable())
                }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 12)
        }
        .surface(Theme.radius)
    }

    // One glass bar: seek back (hold to keep going), play/pause, seek forward.
    private var playbackBar: some View {
        HStack(spacing: 0) {
            RepeatButton(symbol: "backward.fill", width: 88, height: 54, bare: true) { tv.press(.rewind) }
            Capsule().fill(Theme.ink(scheme).opacity(0.12)).frame(width: 1, height: 22)
            Button {
                haptic(.medium)
                tv.playPause()
            } label: {
                Image(systemName: "playpause.fill")
                    .font(.system(size: 22, weight: .semibold))
                    .foregroundStyle(Theme.ink(scheme))
                    .frame(width: 96, height: 54)
                    .contentShape(Rectangle())
            }
            .buttonStyle(Pressable())
            Capsule().fill(Theme.ink(scheme).opacity(0.12)).frame(width: 1, height: 22)
            RepeatButton(symbol: "forward.fill", width: 88, height: 54, bare: true) { tv.press(.forward) }
        }
        .liquidGlass(in: Capsule())
    }

    // Back, Home, Mute, and More (Input, the TV's Options menu, typing, settings).
    private var buttonRow: some View {
        HStack(spacing: 0) {
            RoundButton(symbol: "chevron.left", size: 52) { tv.press(.back) }.frame(maxWidth: .infinity)
            RoundButton(symbol: "house", size: 52) { tv.press(.home) }.frame(maxWidth: .infinity)
            RoundButton(symbol: tv.muted ? "speaker.slash.fill" : "speaker.slash", size: 52,
                        tint: tv.muted ? Theme.neon : nil) { tv.press(.mute) }.frame(maxWidth: .infinity)
            Menu {
                Button { tv.press(.input) } label: { Label("Input", systemImage: "rectangle.on.rectangle") }
                Button { tv.press(.options) } label: { Label("TV Options", systemImage: "slider.horizontal.3") }
                if tv.canType {
                    Button { showKeyboard = true } label: { Label("Type on TV", systemImage: "keyboard") }
                }
                Button { showSetup = true } label: { Label("Remote Settings", systemImage: "gearshape") }
            } label: {
                Image(systemName: "ellipsis")
                    .font(.system(size: 18, weight: .semibold))
                    .foregroundStyle(Theme.ink(scheme))
                    .frame(width: 52, height: 52)
                    .liquidGlass(in: Circle(), interactive: true)
            }
            .frame(maxWidth: .infinity)
        }
    }
}

// The volume card: the TV's volume in big dot numbers, a row of dots that fills with it, and small
// + / − that repeat while held. Swipe left or right anywhere on the card to turn it down or up, one
// step for every 7 points, with a tick you can feel for each. Muted, the colour drains to grey.
@MainActor
struct VolumeCard: View {
    let volume: Int?
    let muted: Bool
    let step: (Int) -> Void

    @State private var dragged = 0

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 6) {
                Image(systemName: muted ? "speaker.slash.fill" : "speaker.wave.2.fill")
                    .font(.caption.weight(.semibold))
                Text(muted ? "MUTED" : "VOLUME")
                    .font(.caption.weight(.semibold))
                    .tracking(1.2)
                Spacer()
                RepeatButton(symbol: "minus", width: 40, height: 40, glass: true) { step(-1) }
                RepeatButton(symbol: "plus", width: 40, height: 40, glass: true) { step(1) }
            }
            .foregroundStyle(.white.opacity(0.95))
            HStack(alignment: .bottom, spacing: 10) {
                DotDigits(text: volume.map { String(format: "%02ld", $0) } ?? "--", dot: 7, gap: 3.2)
                    .id(volume ?? -1)
                    .transition(.opacity.combined(with: .scale(scale: 0.96)))
                Text("swipe to adjust")
                    .font(.caption2.weight(.medium))
                    .foregroundStyle(.white.opacity(0.7))
                    .padding(.bottom, 2)
            }
            .animation(.easeOut(duration: 0.18), value: volume)
            DotSlider(level: volume ?? 0)
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 16)
        .background(Glow().saturation(muted ? 0.08 : 1))
        .overlay(Grain().opacity(0.5).allowsHitTesting(false))
        // light catching the top of the glass
        .overlay(LinearGradient(colors: [.white.opacity(0.32), .white.opacity(0)], startPoint: .top, endPoint: .center)
            .allowsHitTesting(false))
        .clipShape(RoundedRectangle(cornerRadius: Theme.radius, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: Theme.radius, style: .continuous)
            .strokeBorder(LinearGradient(colors: [.white.opacity(0.85), .white.opacity(0.12)], startPoint: .top, endPoint: .bottom),
                          lineWidth: 1))
        .shadow(color: Color(hex: 0x6FB83A).opacity(muted ? 0 : 0.30), radius: 24, y: 12)
        .contentShape(RoundedRectangle(cornerRadius: Theme.radius, style: .continuous))
        .gesture(
            DragGesture(minimumDistance: 6)
                .onChanged { value in
                    let steps = Int((value.translation.width / 7).rounded(.towardZero))
                    let delta = steps - dragged
                    guard delta != 0 else { return }
                    dragged = steps
                    tick()
                    step(delta)
                }
                .onEnded { _ in dragged = 0 }
        )
        .animation(.easeOut(duration: 0.3), value: muted)
    }
}

// A row of 25 dots, one for every 4 volume steps; the lit ones fill to the level, the last lit one
// a little bigger.
struct DotSlider: View {
    let level: Int

    var body: some View {
        Canvas { context, size in
            let count = 25
            let gap = size.width / CGFloat(count)
            let lit = level <= 0 ? 0 : Int((Double(min(level, 100)) / 100 * Double(count)).rounded(.up))
            for i in 0..<count {
                let on = i < lit
                let head = i == lit - 1
                let r: CGFloat = head ? 4.6 : (on ? 3.4 : 2.3)
                let center = CGPoint(x: gap * (CGFloat(i) + 0.5), y: size.height / 2)
                context.fill(Path(ellipseIn: CGRect(x: center.x - r, y: center.y - r, width: r * 2, height: r * 2)),
                             with: .color(.white.opacity(on ? (head ? 1 : 0.92) : 0.35)))
            }
        }
        .frame(height: 14)
    }
}

// The touch surface: a field of dots that light up green around your finger and fade when you let go.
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
    private let spacing: CGFloat = 17

    var body: some View {
        GeometryReader { geo in
            let size = geo.size
            let ink = Theme.ink(scheme)
            TimelineView(.animation(minimumInterval: 1.0 / 60, paused: !(touching || fading))) { timeline in
                Canvas { context, area in
                    let strength = touching ? 1 : max(0, 1 - timeline.date.timeIntervalSince(releasedAt) / 0.45)
                    let columns = max(1, Int(area.width / spacing))
                    let rows = max(1, Int(area.height / spacing))
                    let left = (area.width - CGFloat(columns - 1) * spacing) / 2
                    let top = (area.height - CGFloat(rows - 1) * spacing) / 2
                    for row in 0..<rows {
                        for column in 0..<columns {
                            let p = CGPoint(x: left + CGFloat(column) * spacing, y: top + CGFloat(row) * spacing)
                            var radius: CGFloat = 1.1
                            var color = ink.opacity(scheme == .dark ? 0.16 : 0.13)
                            if let focus, strength > 0 {
                                let k = max(0, 1 - hypot(p.x - focus.x, p.y - focus.y) / 95) * strength
                                if k > 0 {
                                    radius = 1.1 + 2.4 * k
                                    color = Theme.neon.opacity(0.2 + 0.8 * k)
                                }
                            }
                            context.fill(Path(ellipseIn: CGRect(x: p.x - radius, y: p.y - radius, width: radius * 2, height: radius * 2)),
                                         with: .color(color))
                        }
                    }
                }
            }
            .liquidGlass(in: RoundedRectangle(cornerRadius: Theme.radius, style: .continuous))
            .contentShape(RoundedRectangle(cornerRadius: Theme.radius, style: .continuous))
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

// A button that presses once on touch, then keeps pressing while held (volume, seeking).
// "glass" is the white style used on the volume card; "bare" leaves out the glass, for buttons that
// sit inside a glass bar.
@MainActor
struct RepeatButton: View {
    let symbol: String
    var width: CGFloat = 64
    var height: CGFloat = 52
    var glass = false
    var bare = false
    let action: () -> Void

    @Environment(\.colorScheme) private var scheme
    @State private var down = false
    @State private var repeater: Task<Void, Never>?

    var body: some View {
        Image(systemName: symbol)
            .font(.system(size: glass ? 15 : 19, weight: .semibold))
            .foregroundStyle(glass ? Color.white : Theme.ink(scheme))
            .frame(width: width, height: height)
            .modifier(ButtonGlass(on: !bare, tint: glass ? Color.white.opacity(0.14) : nil))
            .contentShape(Capsule())
            .scaleEffect(down ? 0.92 : 1)
            .opacity(bare && down ? 0.6 : 1)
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

private struct ButtonGlass: ViewModifier {
    let on: Bool
    let tint: Color?

    func body(content: Content) -> some View {
        if on {
            content.liquidGlass(in: Capsule(), interactive: true, tint: tint)
        } else {
            content
        }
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
                .font(.system(size: size * 0.34, weight: .semibold))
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
