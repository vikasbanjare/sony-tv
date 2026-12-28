import SwiftUI
import UIKit

// The remote: the room and TV with Power, your apps, the touch pad (swipe to move, tap anywhere to
// select), Back and Home, play, mute and More, then the green volume strip. A glass dock at the bottom
// switches between Remote and Lights.
@MainActor
struct RemoteView: View {
    @EnvironmentObject private var tv: Bravia
    @Environment(\.scenePhase) private var phase
    @Environment(\.colorScheme) private var scheme
    @State private var showSetup = false
    @State private var showKeyboard = false
    @State private var tab = Screen.remote
    // What the TV is showing, as far as this remote knows, and a word about the last thing you did.
    @State private var showing = "Home screen"
    @State private var flash: String?
    @State private var flashTask: Task<Void, Never>?
    // Your arrangement of the apps row: packages moved to the front (in order) and packages hidden.
    @AppStorage("appsFront") private var front = ""
    @AppStorage("appsHidden") private var hidden = ""
    @AppStorage("room") private var room = "Living room"

    private enum Screen { case remote, lights, mac }

    var body: some View {
        ZStack {
            DotPage()
            VStack(spacing: 0) {
                // Both stay alive, so the lights aren't searched for again each time you switch.
                ZStack {
                    remote
                        .opacity(tab == .remote ? 1 : 0)
                        .allowsHitTesting(tab == .remote)
                        .accessibilityHidden(tab != .remote)
                    LightsView(showsBack: false, active: tab == .lights)
                        .opacity(tab == .lights ? 1 : 0)
                        .allowsHitTesting(tab == .lights)
                        .accessibilityHidden(tab != .lights)
                    MacView()
                        .opacity(tab == .mac ? 1 : 0)
                        .allowsHitTesting(tab == .mac)
                        .accessibilityHidden(tab != .mac)
                }
                .frame(maxHeight: .infinity)
                .onReceive(NotificationCenter.default.publisher(for: .useTV)) { note in
                    guard let ip = note.object as? String else { return }
                    tv.host = ip
                    tab = .remote
                    Task { await tv.connect(searchIfLost: false) }
                }
                .onReceive(NotificationCenter.default.publisher(for: .showTab)) { note in
                    switch note.object as? String {
                    case "mac": tab = .mac
                    case "lights": tab = .lights
                    default: tab = .remote
                    }
                }
                dock
            }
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
            // For screenshots and tests: launch with "-startTab lights|mac" and "-skipSetup YES".
            switch UserDefaults.standard.string(forKey: "startTab") {
            case "lights": tab = .lights
            case "mac": tab = .mac
            default: break
            }
            LocalNetwork.askPermission()
            await tv.connect()
            if !tv.isSetUp && !UserDefaults.standard.bool(forKey: "skipSetup") { showSetup = true }
        }
        .onChange(of: phase) { _, now in
            if now == .active { Task { await tv.connect() } }
            if now == .background { tv.disconnect() }
        }
    }

    // Remote and Lights in one glass pill; the one you're on is filled in.
    private var dock: some View {
        HStack(spacing: 4) {
            dockButton("Remote", symbol: "appletvremote.gen4", .remote)
            dockButton("Lights", symbol: "lightbulb", .lights)
            dockButton("Mac", symbol: "laptopcomputer", .mac)
        }
        .padding(5)
        .glass(31)
        .padding(.horizontal, 24)
        .padding(.top, 10)
        .padding(.bottom, 6)
    }

    private func dockButton(_ title: String, symbol: String, _ screen: Screen) -> some View {
        let on = tab == screen
        return Button {
            haptic()
            withAnimation(.snappy(duration: 0.25)) { tab = screen }
        } label: {
            HStack(spacing: 7) {
                Image(systemName: symbol).font(.system(size: 16))
                Text(title).font(.system(size: 15))
            }
            .foregroundStyle(on ? Look.page(scheme) : Look.ink(scheme))
            .frame(maxWidth: .infinity)
            .frame(height: 52)
            .background { if on { Capsule().fill(Look.ink(scheme)) } }
            .contentShape(Capsule())
        }
        .buttonStyle(Pressable())
        .accessibilityAddTraits(on ? .isSelected : [])
    }

    private var remote: some View {
        ZStack {
            VStack(spacing: 12) {
                header
                if let banner = statusBanner { banner }
                if tv.state == .on { inputRow }
                if !rowApps.isEmpty { appsRow }
                Clickpad(status: padStatus, flash: flash, send: { tv.press($0) }, did: say)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                buttons
                volume
            }
            .padding(.horizontal, 20)
            .padding(.top, 6)

            if let notice = tv.notice {
                VStack {
                    Spacer()
                    Text(notice)
                        .font(.footnote)
                        .foregroundStyle(Look.ink(scheme))
                        .multilineTextAlignment(.center)
                        .padding(.horizontal, 16)
                        .padding(.vertical, 12)
                        .glass(18)
                        .padding(.horizontal, 24)
                        .padding(.bottom, 170)
                }
                .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
        .animation(.spring(response: 0.35, dampingFraction: 0.85), value: tv.notice)
    }

    // "Living room TV" with a green On tag (tap for settings), and Power.
    private var header: some View {
        HStack(alignment: .center, spacing: 10) {
            Button { showSetup = true } label: {
                HStack(spacing: 10) {
                    HStack(spacing: 0) {
                        Text(room.isEmpty ? "" : room + " ").foregroundStyle(Look.mute(scheme))
                        Text("TV").foregroundStyle(Look.ink(scheme))
                    }
                    .font(.system(size: 26, weight: .light))
                    .tracking(-0.6)
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
                    Text(statusText)
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(tv.state == .on ? Look.green(scheme) : Look.mute(scheme))
                        .padding(.horizontal, 9)
                        .padding(.vertical, 4)
                        .background(RoundedRectangle(cornerRadius: 10, style: .continuous)
                            .fill((tv.state == .on ? Look.green(scheme) : Color.gray).opacity(tv.state == .on ? 0.13 : 0.16)))
                }
            }
            .buttonStyle(.plain)
            .accessibilityLabel("\(room) TV, \(statusText). Remote settings")
            Spacer(minLength: 0)
            SoftCircle(symbol: "power", size: 48, tint: tv.state == .on ? Look.green(scheme) : Look.mute(scheme)) { tv.power() }
                .accessibilityLabel("Power")
        }
        .frame(minHeight: 52)
    }

    private var statusText: String {
        switch tv.state {
        case .on: return "On"
        case .standby: return "Standby"
        case .connecting: return "Connecting"
        case .needsSetup: return "Set up"
        case .failed: return tv.fix == .wake ? "Asleep" : "Offline"
        }
    }

    // When the TV isn't answering: what's wrong in a few words, and the one button that fixes it.
    private var statusBanner: AnyView? {
        let text: String, action: String?, run: () -> Void
        if tv.searching {
            text = "Looking for your TV on this Wi-Fi…"; action = nil; run = {}
        } else if case .failed(let why) = tv.state {
            text = why
            switch tv.fix {
            case .wake: action = "Wake TV"; run = { tv.wake() }
            case .setup: action = "Set up"; run = { showSetup = true }
            default: action = "Search again"; run = { Task { await tv.connect() } }
            }
        } else if tv.state == .needsSetup {
            text = "No TV found on this Wi-Fi yet."; action = "Search"; run = { Task { await tv.connect() } }
        } else {
            return nil
        }
        return AnyView(HStack(spacing: 10) {
            if tv.searching { ProgressView().controlSize(.small) }
            Text(text)
                .font(.system(size: 13))
                .foregroundStyle(Look.ink(scheme))
                .lineLimit(3)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
            if let action {
                Button(action) { haptic(); run() }
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(Color.black.opacity(0.85))
                    .padding(.horizontal, 14)
                    .frame(height: 34)
                    .background(Capsule().fill(Look.green(scheme)))
                    .buttonStyle(.plain)
            }
        }
        .padding(.leading, 14)
        .padding(.trailing, 6)
        .padding(.vertical, 6)
        .frame(minHeight: 46)
        .background(RoundedRectangle(cornerRadius: 23, style: .continuous).fill(Look.ink(scheme).opacity(0.07)))
        .transition(.opacity))
    }

    // HDMI inputs, with the TV's own names when it gives them; then picture modes when the TV shares them.
    private var inputRow: some View {
        ScrollView(.horizontal) {
            HStack(spacing: 8) {
                ForEach(tv.inputs.filter { $0.connected || $0.port == tv.input }) { input in
                    pill(input.title, on: tv.input == input.port) { tv.setInput(input.port); say(input.title) }
                }
                if !tv.pictureModes.isEmpty {
                    Rectangle().fill(Look.mute(scheme).opacity(0.3)).frame(width: 1, height: 18)
                    ForEach(tv.pictureModes, id: \.self) { mode in
                        pill(modeName(mode), on: tv.pictureMode == mode) { tv.setPictureMode(mode); say(modeName(mode)) }
                    }
                }
            }
            .padding(.horizontal, 2)
        }
        .scrollIndicators(.hidden)
        .frame(height: 34)
    }

    private func pill(_ title: String, on: Bool, action: @escaping () -> Void) -> some View {
        Button { haptic(); action() } label: {
            Text(title)
                .font(.system(size: 13, weight: on ? .semibold : .regular))
                .foregroundStyle(on ? Color.black.opacity(0.85) : Look.ink(scheme))
                .padding(.horizontal, 13)
                .frame(height: 32)
                .background(Capsule().fill(on ? Look.ink(scheme) : Look.ink(scheme).opacity(0.07)))
                .overlay(Capsule().strokeBorder(Look.ink(scheme).opacity(on ? 0 : 0.1), lineWidth: 1))
        }
        .buttonStyle(.plain)
    }

    // "dolbyVisionBright" → "Dolby vision bright".
    private func modeName(_ mode: String) -> String {
        let spaced = mode.replacingOccurrences(of: "([a-z])([A-Z])", with: "$1 $2", options: .regularExpression)
        return spaced.prefix(1).uppercased() + spaced.dropFirst().lowercased()
    }

    // The line at the top of the pad when you're not touching it.
    private var padStatus: String {
        switch tv.state {
        case .on: return showing == "Home screen" ? showing : showing + (tv.playing ? " · playing" : " · paused")
        case .standby: return "TV in standby"
        case .connecting: return "Connecting…"
        case .needsSetup: return "Set up your TV"
        case .failed: return tv.fix == .wake ? "TV asleep · tap Wake TV" : "TV not found"
        }
    }

    // Shows a word about what you just did in the pad's label for a moment.
    private func say(_ text: String) {
        flash = text
        flashTask?.cancel()
        flashTask = Task { @MainActor in
            try? await Task.sleep(nanoseconds: 1_200_000_000)
            if !Task.isCancelled { flash = nil }
        }
    }

    // Back and Home large on the left; play, mute and More smaller on the right.
    private var buttons: some View {
        GlassRow {
            HStack(spacing: 10) {
                SoftCircle(symbol: "chevron.left", size: 64) { tv.press(.back); say("Back") }
                    .accessibilityLabel("Back")
                SoftCircle(symbol: "house", size: 64) { tv.press(.home); showing = "Home screen"; say("Home") }
                    .accessibilityLabel("Home")
                Spacer(minLength: 0)
                SoftCircle(symbol: tv.playing ? "pause.fill" : "play.fill", size: 48) {
                    let was = tv.playing
                    tv.playPause()
                    say(was ? "Pause" : "Play")
                }
                .accessibilityLabel(tv.playing ? "Pause" : "Play")
                SoftCircle(symbol: tv.muted ? "speaker.slash.fill" : "speaker.wave.2", size: 48, selected: tv.muted) {
                    let was = tv.muted
                    tv.press(.mute)
                    say(was ? "Sound on" : "Muted")
                }
                .accessibilityLabel(tv.muted ? "Unmute" : "Mute")
                moreMenu
            }
        }
    }

    // The green strip: −, the level in dots, a dotted slider, +. Hold − or + to keep going.
    private var volume: some View {
        let value = tv.volume
        return HStack(spacing: 12) {
            RepeatButton(symbol: "minus", width: 46, height: 46, circle: true) { tv.stepVolume(-1) }
                .accessibilityLabel("Volume down")
            DotDigits(text: value.map { "\($0)" } ?? "--", dot: 3.4, gap: 2.2, color: .white)
                .opacity(tv.muted ? 0.5 : 1)
                .accessibilityLabel(value.map { "Volume \($0)" } ?? "Volume unknown")
            DotMeter(value: Binding(get: { tv.volume ?? 0 }, set: { tv.setVolume($0) }))
                .opacity(value == nil ? 0.4 : 1)
                .disabled(value == nil)
            RepeatButton(symbol: "plus", width: 46, height: 46, circle: true) { tv.stepVolume(1) }
                .accessibilityLabel("Volume up")
        }
        .padding(.horizontal, 12)
        .frame(height: 72)
        .background {
            Capsule().fill(Look.volume)
                .overlay(Capsule().strokeBorder(LinearGradient(colors: [.white.opacity(0.35), .clear], startPoint: .top, endPoint: .center), lineWidth: 1.2))
                .shadow(color: Color(hex: 0x1FA64A).opacity(0.5), radius: 15, y: 14)
        }
        .saturation(tv.muted ? 0.15 : 1)
        .animation(.easeOut(duration: 0.2), value: tv.muted)
    }

    // The apps row in your order: the ones you moved to the front first, then the rest; hidden ones left out.
    private var rowApps: [TVApp] {
        let firsts = front.split(separator: ",").map(String.init)
        let gone = Set(hidden.split(separator: ",").map(String.init))
        let shown = tv.apps.filter { !gone.contains($0.package) }
        let lead = firsts.compactMap { p in shown.first { $0.package == p } }
        return lead + shown.filter { !firsts.contains($0.package) }
    }

    private func moveToFront(_ app: TVApp) {
        haptic(.medium)
        let rest = front.split(separator: ",").map(String.init).filter { $0 != app.package }
        withAnimation(.snappy) { front = ([app.package] + rest).joined(separator: ",") }
    }

    private func hide(_ app: TVApp) {
        haptic(.medium)
        let list = hidden.split(separator: ",").map(String.init).filter { $0 != app.package }
        withAnimation(.snappy) { hidden = (list + [app.package]).joined(separator: ",") }
    }

    // Your TV apps in one row with their logos: swipe sideways, tap to open.
    private var appsRow: some View {
        ScrollView(.horizontal) {
            LazyHStack(spacing: 16) {
                ForEach(rowApps) { app in
                    Button {
                        haptic(.medium)
                        tv.open(app)
                        showing = app.title
                        say("Opening \(app.title)")
                    } label: {
                        VStack(spacing: 6) {
                            AppIcon(app: app, data: tv.logos[app.package], size: 56)
                                .shadow(color: .black.opacity(0.35), radius: 8, y: 6)
                            Text(app.title)
                                .font(.system(size: 11))
                                .foregroundStyle(Look.mute(scheme))
                                .lineLimit(1)
                                .frame(width: 62)
                        }
                    }
                    .buttonStyle(Pressable())
                    .accessibilityLabel("Open \(app.title)")
                    .contextMenu {
                        Button { moveToFront(app) } label: { Label("Move to front", systemImage: "arrow.left.to.line") }
                        Button(role: .destructive) { hide(app) } label: { Label("Hide", systemImage: "eye.slash") }
                    }
                }
            }
            .scrollTargetLayout()
            .padding(.vertical, 6)
        }
        .scrollIndicators(.hidden)
        .scrollTargetBehavior(.viewAligned)
        .contentMargins(.horizontal, 20, for: .scrollContent)
        .padding(.horizontal, -20)
        .frame(height: 92)
    }

    private var moreMenu: some View {
        Menu {
            Section {
                Button { tv.press(.rewind) } label: { Label("Rewind", systemImage: "backward.fill") }
                Button { tv.press(.forward) } label: { Label("Fast forward", systemImage: "forward.fill") }
            }
            Section {
                Button { tv.press(.input) } label: { Label("Input", systemImage: "rectangle.on.rectangle") }
                Button { tv.press(.options) } label: { Label("TV Options", systemImage: "slider.horizontal.3") }
                Menu {
                    ForEach([15, 30, 45, 60, 90, 120], id: \.self) { minutes in
                        Button("\(minutes) minutes") { tv.setSleep(minutes) }
                    }
                    if tv.sleepMinutes > 0 { Button("Turn off timer", role: .destructive) { tv.setSleep(0) } }
                } label: {
                    Label(tv.sleepMinutes > 0 ? "Sleep timer · \(tv.sleepMinutes) min left" : "Sleep timer",
                          systemImage: "moon.zzz")
                }
                if tv.canType {
                    Button { showKeyboard = true } label: { Label("Type on TV", systemImage: "keyboard") }
                }
                if !hidden.isEmpty {
                    Button { withAnimation(.snappy) { hidden = "" } } label: { Label("Show hidden apps", systemImage: "eye") }
                }
                Button { showSetup = true } label: { Label("Remote Settings", systemImage: "gearshape") }
            }
        } label: {
            Image(systemName: "ellipsis")
                .font(.system(size: 16, weight: .medium))
                .foregroundStyle(Look.ink(scheme))
                .frame(width: 48, height: 48)
                .glass(24)
        }
        .accessibilityLabel("More")
    }
}

// Groups glass shapes so iOS 26 can blend them as they move, like Control Center. Older iOS: as is.
struct GlassRow<Content: View>: View {
    @ViewBuilder var content: Content
    var body: some View {
        if #available(iOS 26.0, *) {
            GlassEffectContainer(spacing: 10) { content }
        } else {
            content
        }
    }
}

// The touch pad: a glassy slab with a fine grid of dots and no buttons on it.
//   Touch: the dots around your finger light up green, with a soft glow under it, and fade when you let go.
//   Swipe: the first move goes as soon as the finger starts moving (so short flicks always count), in
//   the direction it started; then one more step for every 48 points along that same direction, so a
//   long swipe goes further and can come back. Locking the direction stops a thumb's natural curve on
//   a sideways swipe from turning into up or down.
//   Tap anywhere: select (OK), with a green ring going out from where you tapped.
// A label at the top says what the TV is showing, or for a moment what you just did.
@MainActor
struct Clickpad: View {
    var status: String
    var flash: String?
    let send: (RemoteKey) -> Void
    var did: (String) -> Void = { _ in }
    @Environment(\.colorScheme) private var scheme
    @AppStorage("padUses") private var uses = 0
    @State private var focus: CGPoint?
    @State private var touching = false
    @State private var releasedAt = Date.distantPast
    @State private var fading = false
    @State private var anchor: CGPoint?
    @State private var moved = false
    @State private var lock: Lock?
    @State private var rings: [Ring] = []

    private enum Lock { case sideways, upDown }
    private struct Ring: Identifiable { let id = UUID(); let at: CGPoint; let start: Date }
    private let step: CGFloat = 48
    private let spacing: CGFloat = 16

    var body: some View {
        Group {
            let shape = RoundedRectangle(cornerRadius: 34, style: .continuous)
            let glow = Look.green(scheme)
            let dotColour = Look.dot(scheme)
            ZStack {
                TimelineView(.animation(minimumInterval: 1.0 / 60, paused: !(touching || fading || !rings.isEmpty))) { timeline in
                    Canvas { context, area in
                        let now = timeline.date
                        let strength = touching ? 1 : max(0, 1 - now.timeIntervalSince(releasedAt) / 0.4)
                        let columns = max(1, Int(area.width / spacing))
                        let rows = max(1, Int(area.height / spacing))
                        let left = (area.width - CGFloat(columns - 1) * spacing) / 2
                        let top = (area.height - CGFloat(rows - 1) * spacing) / 2
                        if let focus, strength > 0 {
                            context.fill(Path(ellipseIn: CGRect(x: focus.x - 75, y: focus.y - 75, width: 150, height: 150)),
                                         with: .radialGradient(Gradient(colors: [glow.opacity(0.28 * strength), glow.opacity(0)]),
                                                               center: focus, startRadius: 0, endRadius: 75))
                        }
                        for row in 0..<rows {
                            for column in 0..<columns {
                                let p = CGPoint(x: left + CGFloat(column) * spacing, y: top + CGFloat(row) * spacing)
                                var radius: CGFloat = 1.1
                                var colour = dotColour
                                if let focus, strength > 0 {
                                    let k = max(0, 1 - hypot(p.x - focus.x, p.y - focus.y) / 74) * strength
                                    if k > 0 {
                                        radius = 1.1 + 1.1 * k
                                        colour = glow.opacity(0.3 + 0.7 * k)
                                    }
                                }
                                context.fill(Path(ellipseIn: CGRect(x: p.x - radius, y: p.y - radius, width: radius * 2, height: radius * 2)),
                                             with: .color(colour))
                            }
                        }
                        // Rings going out from each tap.
                        for ring in rings {
                            let t = min(1, now.timeIntervalSince(ring.start) / 0.55)
                            let r = 8 + 56 * t
                            let circle = Path(ellipseIn: CGRect(x: ring.at.x - r, y: ring.at.y - r, width: r * 2, height: r * 2))
                            context.stroke(circle, with: .color(glow.opacity(1 - t)), lineWidth: 2)
                            context.stroke(circle, with: .color(glow.opacity(0.35 * (1 - t))), lineWidth: 10)
                        }
                    }
                }
                VStack {
                    label
                    Spacer()
                    Text("Swipe to move · tap anywhere to select")
                        .font(.system(size: 12))
                        .foregroundStyle(Look.mute(scheme))
                        .opacity(uses < 4 ? 1 : 0)
                        .animation(.easeOut(duration: 0.6), value: uses)
                }
                .padding(.vertical, 14)
                .allowsHitTesting(false)
            }
            .background {
                shape.fill(LinearGradient(colors: Look.pad(scheme), startPoint: .top, endPoint: .bottom))
                    .overlay(shape.strokeBorder(LinearGradient(colors: [Look.edge(scheme), .clear], startPoint: .top, endPoint: .center), lineWidth: 1.2))
                    .shadow(color: .black.opacity(scheme == .dark ? 0.5 : 0.1), radius: 18, y: 12)
            }
            .clipShape(shape)
            .contentShape(shape)
            .scaleEffect(touching ? 0.995 : 1)
            .animation(.easeOut(duration: 0.1), value: touching)
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { changed($0) }
                    .onEnded { ended($0) }
            )
            .accessibilityElement()
            .accessibilityLabel("Touch pad")
            .accessibilityHint("Swipe to move, double-tap to select")
            .accessibilityAction { send(.ok) }
        }
    }

    // A small pill: what the TV is showing, or in green for a moment, what you just did.
    private var label: some View {
        let active = flash != nil
        return HStack(spacing: 7) {
            Circle().fill(active || status.contains("·") || status == "Home screen" ? Look.green(scheme) : Look.mute(scheme))
                .frame(width: 6, height: 6)
            Text(flash ?? status)
                .font(.system(size: 12, weight: .medium))
                .lineLimit(1)
        }
        .foregroundStyle(active ? Look.green(scheme) : Look.ink(scheme))
        .padding(.horizontal, 12)
        .frame(height: 30)
        .background(Capsule().fill(active ? Look.green(scheme).opacity(0.18) : Color.gray.opacity(0.13)))
        .animation(.easeOut(duration: 0.15), value: flash)
    }

    private func changed(_ value: DragGesture.Value) {
        focus = value.location
        touching = true
        if anchor == nil {
            anchor = value.startLocation
            moved = false
            lock = nil
        }
        let t = value.translation
        if !moved {
            guard hypot(t.width, t.height) > 14 else { return }
            moved = true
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

    private func ended(_ value: DragGesture.Value) {
        let wasTap = !moved
        anchor = nil
        moved = false
        lock = nil
        touching = false
        releasedAt = Date()
        fading = true
        if uses < 4 { uses += 1 }
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 450_000_000)
            if !touching { fading = false }
        }
        guard wasTap else { return }
        haptic(.medium)
        send(.ok)
        did("Select")
        let ring = Ring(at: value.location, start: Date())
        rings.append(ring)
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 600_000_000)
            rings.removeAll { $0.id == ring.id }
        }
    }

    private func stepOnce(_ key: RemoteKey) {
        tick()
        send(key)
        switch key {
        case .up: did("Move up")
        case .down: did("Move down")
        case .left: did("Move left")
        case .right: did("Move right")
        default: break
        }
    }
}

// A thin icon that presses once on touch, then keeps pressing while held (volume, seeking).
// "circle" puts it in a small round chip (the volume strip's − and +).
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
            .font(.system(size: 16, weight: .medium))
            .foregroundStyle(circle ? Look.chipInk(scheme) : Look.ink(scheme))
            .frame(width: width, height: height)
            .background {
                if circle {
                    Circle().fill(Look.chip(scheme))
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
        let image = data.flatMap { UIImage(data: $0) }
        let look = image.map { IconLook.of($0, key: app.package) }
        ZStack {
            // A logo with see-through parts gets a backdrop it shows up on: light behind a dark logo, dark behind a light one.
            if let look, look.seeThrough {
                Color(hex: look.dark ? 0xF4F2EE : (Self.isLight(app.background) ? 0x1C1C1E : app.background))
            } else {
                Color(hex: app.background)
            }
            if let image {
                if abs(image.size.width - image.size.height) < 2, look?.seeThrough != true {
                    Image(uiImage: image).resizable().scaledToFill()
                } else {
                    Image(uiImage: image).resizable().scaledToFit().padding(size * 0.1)
                }
            } else {
                Text(String(app.title.prefix(1)))
                    .font(.system(size: size * 0.45, weight: .bold, design: .rounded))
                    .foregroundStyle(Color(hex: app.foreground))
            }
        }
        .frame(width: size, height: size)
        .clipShape(shape)
        .overlay(shape.strokeBorder(Color.black.opacity(0.06), lineWidth: 0.5))
    }

    private static func isLight(_ hex: UInt32) -> Bool {
        let r = Double((hex >> 16) & 0xFF), g = Double((hex >> 8) & 0xFF), b = Double(hex & 0xFF)
        return (0.299 * r + 0.587 * g + 0.114 * b) / 255 > 0.6
    }
}

// Whether an icon has see-through parts, and whether what's drawn is dark. Worked out once per app.
@MainActor
enum IconLook {
    struct Look { let seeThrough: Bool; let dark: Bool }
    private static var cache: [String: Look] = [:]

    static func of(_ image: UIImage, key: String) -> Look {
        if let known = cache[key] { return known }
        var look = Look(seeThrough: false, dark: false)
        let n = 32
        var pixels = [UInt8](repeating: 0, count: n * n * 4)
        if let cg = image.cgImage,
           let context = CGContext(data: &pixels, width: n, height: n, bitsPerComponent: 8, bytesPerRow: n * 4,
                                   space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) {
            context.draw(cg, in: CGRect(x: 0, y: 0, width: n, height: n))
            var clear = 0, weight = 0.0, light = 0.0
            for i in stride(from: 0, to: pixels.count, by: 4) {
                let a = Double(pixels[i + 3]) / 255
                if a < 0.5 { clear += 1 }
                guard a > 0.1 else { continue }
                let r = Double(pixels[i]) / 255 / a, g = Double(pixels[i + 1]) / 255 / a, b = Double(pixels[i + 2]) / 255 / a
                light += (0.299 * r + 0.587 * g + 0.114 * b) * a
                weight += a
            }
            look = Look(seeThrough: Double(clear) / Double(n * n) > 0.12, dark: weight > 0 && light / weight < 0.45)
        }
        cache[key] = look
        return look
    }
}
