import SwiftUI
import UIKit

// The remote in the soft look: a pale dotted page, the room and power at the top, the volume as one big
// thin number, a card with slide to pause, then a pastel wash with Back and Home tiles, and a floating
// bar with the touch pad, mute and More (your apps, Input, Options, typing, Lights, settings).
@MainActor
struct RemoteView: View {
    @EnvironmentObject private var tv: Bravia
    @Environment(\.scenePhase) private var phase
    @Environment(\.colorScheme) private var scheme
    @State private var showSetup = false
    @State private var showKeyboard = false
    @State private var showLights = false
    @State private var showPad = false

    var body: some View {
        ZStack {
            DotPage(pitch: 7, base: 0xF1F1F3)
            GeometryReader { geo in
                VStack(spacing: 0) {
                    Spacer(minLength: 0)
                    Wash().frame(height: geo.size.height * 0.58)
                }
            }
            .ignoresSafeArea()

            VStack(alignment: .leading, spacing: 0) {
                header
                if case .failed(let text) = tv.state {
                    Text(text)
                        .font(.footnote)
                        .foregroundStyle(Theme.softGrey(scheme))
                        .padding(.top, 6)
                }
                volume.padding(.top, 14)
                nowPlaying.padding(.top, 12)
                Spacer(minLength: 14)
                HStack(spacing: 12) {
                    tile("Back", symbol: "chevron.left", key: .back)
                    tile("Home", symbol: "house", key: .home)
                }
                bottomBar.padding(.top, 14)
            }
            .padding(.horizontal, 20)
            .padding(.top, 6)
            .padding(.bottom, 6)

            if let notice = tv.notice {
                VStack {
                    Spacer()
                    Text(notice)
                        .font(.footnote)
                        .foregroundStyle(Theme.softText(scheme))
                        .multilineTextAlignment(.center)
                        .padding(.horizontal, 16)
                        .padding(.vertical, 12)
                        .soft(18)
                        .padding(.horizontal, 24)
                        .padding(.bottom, 100)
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
        .sheet(isPresented: $showPad) {
            pad
                .presentationDetents([.fraction(0.74), .large])
                .presentationDragIndicator(.visible)
                .presentationCornerRadius(38)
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

    // "Living room (TV)" opens settings; the status pill; power.
    private var header: some View {
        HStack(spacing: 10) {
            Button { showSetup = true } label: {
                HStack(spacing: 6) {
                    (Text("Living room ").foregroundStyle(Theme.softGrey(scheme).opacity(0.75))
                        + Text("(TV)").foregroundStyle(Theme.softText(scheme)))
                        .font(.system(size: 22))
                        .tracking(-0.6)
                        .lineLimit(1)
                    Image(systemName: "chevron.down")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(Theme.softGrey(scheme))
                }
            }
            .buttonStyle(Pressable())
            Spacer(minLength: 4)
            HStack(spacing: 6) {
                Circle().fill(tv.state == .on ? Theme.green : Theme.softGrey(scheme)).frame(width: 7, height: 7)
                Text(statusText).font(.system(size: 13)).foregroundStyle(Theme.softText(scheme))
            }
            .padding(.horizontal, 12)
            .frame(height: 34)
            .soft(17)
            SoftCircle(symbol: "power", size: 48, tint: tv.state == .on ? Theme.green : nil) { tv.power() }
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

    // The volume as one big thin number with grey leading zeros; hold − or + to keep going.
    private var volume: some View {
        let value = tv.volume
        let digits = value.map { String($0) } ?? "--"
        let lead = value.map { $0 >= 100 ? "" : $0 >= 10 ? "0" : "00" } ?? "0"
        return HStack(alignment: .bottom) {
            VStack(alignment: .leading, spacing: -8) {
                (Text(lead).foregroundStyle(Theme.softGrey(scheme).opacity(0.55))
                    + Text(digits).foregroundStyle(tv.muted ? Theme.softGrey(scheme) : Theme.softText(scheme)))
                    .font(.system(size: 104, weight: .thin))
                    .monospacedDigit()
                    .tracking(-4)
                    .lineLimit(1)
                    .minimumScaleFactor(0.6)
                    .contentTransition(.numericText())
                    .animation(.snappy, value: value)
                Text(tv.muted ? "muted" : "volume")
                    .font(.system(size: 15))
                    .foregroundStyle(Theme.softGrey(scheme))
            }
            Spacer()
            VStack(spacing: 10) {
                RepeatButton(symbol: "plus", width: 50, height: 50) { tv.stepVolume(1) }
                    .soft(25, fill: scheme == .dark ? Theme.softFill(scheme) : Color(hex: 0xECECEC))
                RepeatButton(symbol: "minus", width: 50, height: 50) { tv.stepVolume(-1) }
                    .soft(25, fill: scheme == .dark ? Theme.softFill(scheme) : Color(hex: 0xECECEC))
            }
            .padding(.bottom, 4)
        }
    }

    // White-to-lavender card: what the TV is doing, seek (hold to keep going), and slide to pause.
    private var nowPlaying: some View {
        let on = tv.state == .on
        let dark = scheme == .dark
        return VStack(alignment: .leading, spacing: 0) {
            Text(!on ? "Your TV is\n\(statusText.lowercased())" : tv.playing ? "Playing on\nyour TV" : "Paused on\nyour TV")
                .font(.system(size: 24))
                .tracking(-0.7)
                .foregroundStyle(Theme.softText(scheme))
                .lineSpacing(1)
            Rectangle().fill(Theme.softGrey(scheme).opacity(0.3)).frame(height: 0.5).padding(.vertical, 12)
            HStack {
                Text("Hold to seek").font(.system(size: 13)).foregroundStyle(Theme.softGrey(scheme))
                Spacer()
                RepeatButton(symbol: "backward.fill", width: 46, height: 30) { tv.press(.rewind) }
                RepeatButton(symbol: "forward.fill", width: 46, height: 30) { tv.press(.forward) }
            }
            SlideTrack(label: tv.playing ? "Slide to pause" : "Slide to play",
                       symbol: tv.playing ? "pause.fill" : "play.fill") { tv.playPause() }
                .padding(.top, 12)
        }
        .padding(20)
        .soft(46, fill: LinearGradient(colors: dark ? [Color(hex: 0x232325), Color(hex: 0x1D1B22)]
                                                    : [.white, Color(hex: 0xEFEAF4)],
                                       startPoint: .top, endPoint: .bottom))
        .shadow(color: Color(hex: 0xB9A6D6).opacity(dark ? 0 : 0.28), radius: 22, y: 14)
    }

    // A see-through tile on the wash: the name at the top, a round icon at the bottom left.
    private func tile(_ title: String, symbol: String, key: RemoteKey) -> some View {
        Button {
            haptic(.medium)
            tv.press(key)
        } label: {
            VStack(alignment: .leading) {
                Text(title).font(.system(size: 20)).tracking(-0.4)
                Spacer(minLength: 8)
                Image(systemName: symbol)
                    .font(.system(size: 16))
                    .frame(width: 44, height: 44)
                    .background(Circle().fill(.white.opacity(0.28)))
                    .overlay(Circle().strokeBorder(.white.opacity(0.55), lineWidth: 0.8))
            }
            .foregroundStyle(.white)
            .padding(18)
            .frame(maxWidth: .infinity, minHeight: 104, maxHeight: 150, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: 36, style: .continuous).fill(.white.opacity(0.18)))
            .overlay(RoundedRectangle(cornerRadius: 36, style: .continuous).strokeBorder(.white.opacity(0.4), lineWidth: 0.8))
            .contentShape(RoundedRectangle(cornerRadius: 36, style: .continuous))
        }
        .buttonStyle(Pressable())
    }

    // Touch pad, Mute, More.
    private var bottomBar: some View {
        HStack(spacing: 10) {
            Button {
                haptic(.medium)
                showPad = true
            } label: {
                HStack(spacing: 8) {
                    Image(systemName: "hand.point.up.left")
                    Text("Touch pad")
                }
                .font(.system(size: 17))
                .foregroundStyle(Color(hex: 0x1F3B22))
                .frame(maxWidth: .infinity)
                .frame(height: 62)
                .modifier(PillGlass())
            }
            .buttonStyle(Pressable())
            SoftCircle(symbol: tv.muted ? "speaker.slash.fill" : "speaker.slash", size: 62,
                       tint: tv.muted ? Theme.green : nil) { tv.press(.mute) }
            moreMenu
        }
    }

    private var moreMenu: some View {
        Menu {
            Section("Apps") {
                ForEach(tv.apps) { app in
                    Button { haptic(.medium); tv.open(app) } label: {
                        Label {
                            Text(app.title)
                        } icon: {
                            if let data = tv.logos[app.package], let image = UIImage(data: data) {
                                Image(uiImage: image)
                            } else {
                                Image(systemName: "play.rectangle")
                            }
                        }
                    }
                }
            }
            Section {
                Button { tv.press(.input) } label: { Label("Input", systemImage: "rectangle.on.rectangle") }
                Button { tv.press(.options) } label: { Label("TV Options", systemImage: "slider.horizontal.3") }
                if tv.canType {
                    Button { showKeyboard = true } label: { Label("Type on TV", systemImage: "keyboard") }
                }
                Button { showLights = true } label: { Label("Lights", systemImage: "lightbulb.2") }
                Button { showSetup = true } label: { Label("Remote Settings", systemImage: "gearshape") }
            }
        } label: {
            Image(systemName: "ellipsis")
                .font(.system(size: 19))
                .foregroundStyle(Theme.softText(scheme))
                .frame(width: 62, height: 62)
                .soft(31, fill: scheme == .dark ? Theme.softFill(scheme) : Color(hex: 0xECECEC))
        }
    }

    // The touch pad sheet: the pad, then Back, seek, play/pause and Home.
    private var pad: some View {
        VStack(spacing: 16) {
            Clickpad { tv.press($0) }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            HStack(spacing: 0) {
                SoftCircle(symbol: "chevron.left", size: 54) { tv.press(.back) }.frame(maxWidth: .infinity)
                RepeatButton(symbol: "backward.fill", width: 54, height: 54) { tv.press(.rewind) }.frame(maxWidth: .infinity)
                SoftCircle(symbol: "playpause.fill", size: 54, tint: Theme.green) { tv.playPause() }.frame(maxWidth: .infinity)
                RepeatButton(symbol: "forward.fill", width: 54, height: 54) { tv.press(.forward) }.frame(maxWidth: .infinity)
                SoftCircle(symbol: "house", size: 54) { tv.press(.home) }.frame(maxWidth: .infinity)
            }
        }
        .padding(.horizontal, 20)
        .padding(.top, 28)
        .padding(.bottom, 12)
        .background(DotPage(pitch: 7, base: 0xF1F1F3))
    }
}

// Pale green glass for the Touch pad pill (real Liquid Glass on iOS 26).
struct PillGlass: ViewModifier {
    @ViewBuilder
    func body(content: Content) -> some View {
        if #available(iOS 26.0, *) {
            content.glassEffect(.regular.tint(Color(hex: 0xCDEFC4).opacity(0.6)).interactive(), in: Capsule())
        } else {
            content
                .background(Capsule().fill(Color(hex: 0xE4F4DF).opacity(0.85)))
                .overlay(Capsule().strokeBorder(.white.opacity(0.7), lineWidth: 1))
        }
    }
}

// A pale track with a green knob: drag it to the end (or tap it) to run the action.
@MainActor
struct SlideTrack: View {
    let label: String
    let symbol: String
    let action: () -> Void
    @State private var drag: CGFloat = 0

    var body: some View {
        GeometryReader { geo in
            let knob: CGFloat = 54
            let travel = max(1, geo.size.width - knob - 10)
            ZStack(alignment: .leading) {
                Capsule().fill(.white.opacity(0.75))
                Text(label)
                    .font(.system(size: 15))
                    .foregroundStyle(Color(hex: 0xA3A5A6))
                    .frame(maxWidth: .infinity)
                    .opacity(1 - Double(drag / travel))
                Circle().fill(Theme.green).frame(width: 8, height: 8)
                    .frame(maxWidth: .infinity, alignment: .trailing)
                    .padding(.trailing, 26)
                Image(systemName: symbol)
                    .font(.system(size: 17))
                    .foregroundStyle(.white)
                    .frame(width: knob, height: knob)
                    .background(Circle().fill(LinearGradient(colors: [Color(hex: 0x6DD07A), Theme.green],
                                                             startPoint: .top, endPoint: .bottom)))
                    .shadow(color: Theme.green.opacity(0.45), radius: 10, y: 4)
                    .offset(x: 5 + drag)
                    .gesture(
                        DragGesture(minimumDistance: 0)
                            .onChanged { g in drag = min(travel, max(0, g.translation.width)) }
                            .onEnded { g in
                                if drag > travel * 0.7 || abs(g.translation.width) < 4 {
                                    haptic(.medium)
                                    action()
                                }
                                withAnimation(.spring(response: 0.35, dampingFraction: 0.75)) { drag = 0 }
                            }
                    )
            }
        }
        .frame(height: 64)
    }
}

// The touch pad: a pale card with a fine grid of dots; the dots under your finger light up in a soft
// soft glow and fade when you let go.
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
    // Green under the finger.
    private var glow: Color { Theme.green }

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
                                         with: .radialGradient(Gradient(colors: [glow.opacity(0.3 * strength),
                                                                                 glow.opacity(0)]),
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
                                        colour = glow.opacity(0.35 + 0.65 * k)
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
                    .font(.system(size: 15))
                    .foregroundStyle(Theme.ink(scheme))
                    .frame(width: 88, height: 88)
                    .glass(44)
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
// "circle" puts it in a small glass circle (the volume card's − and +, white on the gradient).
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
            .foregroundStyle(circle ? Color.white : Theme.ink(scheme))
            .frame(width: width, height: height)
            .background {
                if circle {
                    Circle().fill(.white.opacity(0.2))
                        .overlay(Circle().strokeBorder(.white.opacity(0.45), lineWidth: 0.8))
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
