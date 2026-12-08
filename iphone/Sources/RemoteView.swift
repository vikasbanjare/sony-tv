import SwiftUI
import UIKit

// The remote, laid out like the reference designs: calm grey page, off-white cards, thin icons in
// white circles, grey pills, dark-grey dot numbers, and one colour: the green touch pad with dots
// pressed into it. The playback pill floats over the pad's bottom edge.
//   Top to bottom: title and status, the volume card (swipe across it to change the volume), your
//   apps as pills, the touch pad, then Back, Home, Mute and More.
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
                    .overlay(alignment: .bottom) { playbackPill.offset(y: 28) }
                    .padding(.bottom, 28)
                buttonRow
            }
            .padding(.horizontal, 18)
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
        HStack(alignment: .center, spacing: 10) {
            VStack(alignment: .leading, spacing: 0) {
                Text("Living room")
                    .font(.system(size: 15))
                    .foregroundStyle(Theme.soft(scheme))
                Text("Sony BRAVIA")
                    .font(.system(size: 32, weight: .regular))
                    .tracking(-0.8)
                    .foregroundStyle(Theme.ink(scheme))
            }
            Spacer()
            Button { showSetup = true } label: {
                HStack(spacing: 6) {
                    Circle().fill(dotColor).frame(width: 7, height: 7)
                    Text(statusText)
                        .font(.system(size: 14))
                        .foregroundStyle(Theme.ink(scheme).opacity(0.75))
                }
                .padding(.horizontal, 13)
                .frame(height: 34)
                .background(Capsule().fill(Theme.pill(scheme)))
            }
            .buttonStyle(Pressable())
            CircleButton(symbol: "power", size: 42, active: tv.state == .on) { tv.power() }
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

    // Your apps as pills: the app's own small rounded icon and its name. Tap to open on the TV.
    private var appsRow: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(tv.apps) { app in
                    Button {
                        haptic(.medium)
                        tv.open(app)
                    } label: {
                        HStack(spacing: 8) {
                            AppIcon(app: app, data: tv.logos[app.package], size: 28)
                            Text(app.title)
                                .font(.system(size: 14))
                                .foregroundStyle(Theme.ink(scheme))
                                .lineLimit(1)
                        }
                        .padding(.leading, 7)
                        .padding(.trailing, 14)
                        .frame(height: 42)
                        .card(21)
                    }
                    .buttonStyle(Pressable())
                }
            }
            .padding(.horizontal, 2)
            .padding(.vertical, 10)
        }
        .padding(.vertical, -8)
    }

    // Seek back (hold to keep going), play/pause in a dark circle, seek forward, floating over the
    // bottom edge of the touch pad.
    private var playbackPill: some View {
        HStack(spacing: 4) {
            RepeatButton(symbol: "backward", width: 64, height: 48) { tv.press(.rewind) }
            Button {
                haptic(.medium)
                tv.playPause()
            } label: {
                Image(systemName: "playpause.fill")
                    .font(.system(size: 17, weight: .medium))
                    .foregroundStyle(scheme == .dark ? Color.black : Color.white)
                    .frame(width: 48, height: 48)
                    .background(Circle().fill(scheme == .dark ? Color.white : Color(hex: 0x232323)))
            }
            .buttonStyle(Pressable())
            RepeatButton(symbol: "forward", width: 64, height: 48) { tv.press(.forward) }
        }
        .padding(4)
        .card(28)
    }

    // Back, Home, Mute, and More (Input, the TV's Options menu, typing, settings).
    private var buttonRow: some View {
        HStack(spacing: 0) {
            CircleButton(symbol: "chevron.left") { tv.press(.back) }.frame(maxWidth: .infinity)
            CircleButton(symbol: "house") { tv.press(.home) }.frame(maxWidth: .infinity)
            CircleButton(symbol: tv.muted ? "speaker.slash.fill" : "speaker.slash", lit: tv.muted) { tv.press(.mute) }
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
                    .font(.system(size: 19, weight: .light))
                    .foregroundStyle(Theme.ink(scheme))
                    .frame(width: 54, height: 54)
                    .card(27)
            }
            .frame(maxWidth: .infinity)
        }
    }
}

// The volume card, like the reference's "103 mg/dl" card: a thin icon in a white circle, a label and a
// grey hint, − and + in white circles, the TV's volume in big dark dot numbers, and a row of dots that
// fills with it, the lime dot marking the level. Swipe left or right anywhere on the card to turn it
// down or up, one step per 7 points, with a tick for each.
@MainActor
struct VolumeCard: View {
    let volume: Int?
    let muted: Bool
    let step: (Int) -> Void

    @Environment(\.colorScheme) private var scheme
    @State private var dragged = 0

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 10) {
                Image(systemName: muted ? "speaker.slash" : "speaker.wave.2")
                    .font(.system(size: 15, weight: .light))
                    .foregroundStyle(Theme.ink(scheme))
                    .frame(width: 38, height: 38)
                    .card(19)
                VStack(alignment: .leading, spacing: 1) {
                    Text(muted ? "Muted" : "Volume")
                        .font(.system(size: 16))
                        .foregroundStyle(Theme.ink(scheme))
                    Text("Swipe to adjust")
                        .font(.system(size: 12))
                        .foregroundStyle(Theme.soft(scheme))
                }
                Spacer()
                RepeatButton(symbol: "minus", width: 38, height: 38, circle: true) { step(-1) }
                RepeatButton(symbol: "plus", width: 38, height: 38, circle: true) { step(1) }
            }
            HStack(alignment: .bottom, spacing: 8) {
                DotDigits(text: volume.map { String(format: "%02ld", $0) } ?? "--", dot: 5.6, gap: 2.8,
                          color: Theme.ink(scheme).opacity(muted ? 0.3 : 0.9))
                    .id(volume ?? -1)
                    .transition(.opacity)
                Text("of 100")
                    .font(.system(size: 13))
                    .foregroundStyle(Theme.soft(scheme))
                    .padding(.bottom, 1)
            }
            .animation(.easeOut(duration: 0.15), value: volume)
            DotSlider(level: volume ?? 0, muted: muted)
        }
        .padding(18)
        .card()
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
    }
}

// A row of 25 dots, one for every 4 volume steps. Up to the level they're dark (white in dark mode),
// past it faint, and the level itself is a lime dot.
struct DotSlider: View {
    let level: Int
    var muted = false
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let ink = Theme.ink(scheme)
        Canvas { context, size in
            let count = 25
            let gap = size.width / CGFloat(count)
            let lit = level <= 0 ? 0 : Int((Double(min(level, 100)) / 100 * Double(count)).rounded(.up))
            for i in 0..<count {
                let center = CGPoint(x: gap * (CGFloat(i) + 0.5), y: size.height / 2)
                if i == lit - 1 && !muted {
                    let r: CGFloat = 7
                    context.fill(Path(ellipseIn: CGRect(x: center.x - r, y: center.y - r, width: r * 2, height: r * 2)),
                                 with: .color(Theme.lime))
                    context.stroke(Path(ellipseIn: CGRect(x: center.x - r, y: center.y - r, width: r * 2, height: r * 2)),
                                   with: .color(.black.opacity(0.08)), lineWidth: 1)
                } else {
                    let on = i < lit
                    let r: CGFloat = on ? 2.6 : 2.1
                    context.fill(Path(ellipseIn: CGRect(x: center.x - r, y: center.y - r, width: r * 2, height: r * 2)),
                                 with: .color(ink.opacity(on ? (muted ? 0.3 : 0.8) : 0.14)))
                }
            }
        }
        .frame(height: 16)
    }
}

// The touch pad: the green card with a field of dots pressed into it; the dots under your finger
// light up white and fade when you let go.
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
    private let spacing: CGFloat = 16

    var body: some View {
        GeometryReader { geo in
            let size = geo.size
            let shape = RoundedRectangle(cornerRadius: Theme.radius, style: .continuous)
            ZStack {
                PadGlow()
                Grain().opacity(0.45)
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
                                var radius: CGFloat = 1.3
                                var alpha = 0.26
                                if let focus, strength > 0 {
                                    let k = max(0, 1 - hypot(p.x - focus.x, p.y - focus.y) / 95) * strength
                                    if k > 0 {
                                        radius = 1.3 + 2.3 * k
                                        alpha = 0.26 + 0.74 * k
                                    }
                                }
                                context.fill(Path(ellipseIn: CGRect(x: p.x - radius, y: p.y - radius, width: radius * 2, height: radius * 2)),
                                             with: .color(.white.opacity(alpha)))
                            }
                        }
                    }
                }
                // light catching the top edge
                LinearGradient(colors: [.white.opacity(0.22), .white.opacity(0)], startPoint: .top, endPoint: .center)
            }
            .clipShape(shape)
            .overlay(shape.strokeBorder(LinearGradient(colors: [.white.opacity(0.7), .white.opacity(0.1)],
                                                       startPoint: .top, endPoint: .bottom), lineWidth: 1))
            .shadow(color: Color(hex: 0x2A8A3C).opacity(scheme == .dark ? 0.25 : 0.28), radius: 26, y: 16)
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
            .font(.system(size: circle ? 14 : 19, weight: .light))
            .foregroundStyle(Theme.ink(scheme))
            .frame(width: width, height: height)
            .background {
                if circle { Circle().fill(Theme.pill(scheme)) }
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
                .font(.system(size: size * 0.33, weight: .light))
                .foregroundStyle(lit ? Color.black : (active ? Theme.live : Theme.ink(scheme)))
                .frame(width: size, height: size)
                .card(size / 2, fill: lit ? Theme.lime : nil)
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
