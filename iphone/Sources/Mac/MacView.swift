import SwiftUI
import UIKit

// The Mac tab: a trackpad for your Mac (with the helper from mac/install.sh running on it), and
// buttons for copy, paste, Mission Control, volume and more.
//
// On the pad, like a MacBook trackpad:
//   1 finger: move the pointer · tap: click (tap twice: double-click) · touch and hold, then move: drag
//   2 fingers: scroll (it keeps gliding when you flick) · tap: right-click · pinch: zoom in or out
//   3 fingers: swipe up for Mission Control, down for the app's windows, left or right to change desktop
@MainActor
struct MacView: View {
    @StateObject private var mac = MacLink()
    @Environment(\.colorScheme) private var scheme
    @Environment(\.scenePhase) private var phase
    @State private var codeText = ""
    @State private var typing = false
    @State private var skipStream = false   // the field was reset by code, not typed in
    @State private var hint: String?
    @State private var hintTask: Task<Void, Never>?
    @AppStorage("macPadUses") private var uses = 0
    // Sticky modifiers: tap ⌘ then a key (or type) to send ⌘+key; they let go after one use.
    @State private var mods: UInt64 = 0
    @State private var live = ""          // the live keyboard's text: each change is typed on the Mac as it happens
    @FocusState private var liveFocus: Bool
    @State private var volumeDrag = 50
    private static let fn: UInt64 = 1 << 23
    private static let cmd: UInt64 = 1 << 20, opt: UInt64 = 1 << 19, ctrl: UInt64 = 1 << 18, shift: UInt64 = 1 << 17

    var body: some View {
        VStack(spacing: 12) {
            header
            if mac.state == .noCode || mac.state == .wrongCode {
                pairing
            }
            if mac.state == .needsAccess {
                Text("On your Mac: System Settings → Privacy & Security → System & App Protection Override (Accessibility before macOS 27.3) → + → TV Remote Helper, and turn it on. Until then macOS ignores the pointer and keys.")
                    .font(.system(size: 13))
                    .foregroundStyle(Look.mute(scheme))
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            if typing { liveKeyboard }
            if let now = mac.playing { playingStrip(now) }
            if !mac.apps.isEmpty { appRow }
            MacPad(link: mac, did: say)
                .overlay(alignment: .top) { padLabel }
                .overlay(alignment: .bottom) { padHint }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(RoundedRectangle(cornerRadius: 34, style: .continuous)
                    .fill(LinearGradient(colors: Look.pad(scheme), startPoint: .top, endPoint: .bottom)))
                .overlay(RoundedRectangle(cornerRadius: 34, style: .continuous).stroke(Look.edge(scheme), lineWidth: 1))
                .clipShape(RoundedRectangle(cornerRadius: 34, style: .continuous))
            modifierStrip
            keys
        }
        .padding(.horizontal, 20)
        .padding(.top, 6)
        .task { mac.start() }
        .onChange(of: phase) { _, now in
            if now == .active { mac.restart() }
            if now == .background { mac.stop() }
        }
        .onChange(of: mac.clipboard) { _, text in
            guard let text else { return }
            UIPasteboard.general.string = text
            say(text.isEmpty ? "Mac clipboard is empty" : "Copied from Mac")
        }
    }

    // MARK: Pieces

    private var header: some View {
        HStack(alignment: .center, spacing: 10) {
            VStack(alignment: .leading, spacing: 6) {
                Text("Mac")
                    .font(.system(size: 36, weight: .light))
                    .tracking(-1.1)
                    .foregroundStyle(Look.ink(scheme))
                HStack(spacing: 6) {
                    Circle().fill(dotColour).frame(width: 7, height: 7)
                    Text(statusText).font(.system(size: 14)).foregroundStyle(Look.mute(scheme)).lineLimit(1)
                }
            }
            Spacer()
            SoftCircle(symbol: "keyboard", size: 48, selected: typing) {
                typing.toggle()
                liveFocus = typing
            }
                .accessibilityLabel("Type on your Mac")
            Menu {
                Button("Lock screen", systemImage: "lock") { mac.key("lock") }
                Button("Turn display off", systemImage: "display") { mac.key("displayoff") }
                Button("Sleep", systemImage: "moon.zzz") { mac.key("sleep") }
            } label: {
                Image(systemName: "power")
                    .font(.system(size: 16, weight: .medium))
                    .foregroundStyle(Look.ink(scheme))
                    .frame(width: 48, height: 48)
                    .glass(24)
            }
            .accessibilityLabel("Lock, display off or sleep")
            Menu {
                Section("Window") {
                    Button("Fill screen", systemImage: "rectangle.inset.filled") { mac.keyCode(3, flags: Self.ctrl | Self.fn) }
                    Button("Left half", systemImage: "rectangle.lefthalf.inset.filled") { mac.keyCode(123, flags: Self.ctrl | Self.fn) }
                    Button("Right half", systemImage: "rectangle.righthalf.inset.filled") { mac.keyCode(124, flags: Self.ctrl | Self.fn) }
                    Button("Centre", systemImage: "rectangle.center.inset.filled") { mac.keyCode(8, flags: Self.ctrl | Self.fn) }
                    Button("Minimise  ⌘M", systemImage: "minus.rectangle") { mac.keyCode(46, flags: Self.cmd) }
                    Button("Close window  ⌘W", systemImage: "xmark.rectangle") { mac.keyCode(13, flags: Self.cmd) }
                }
                Section("Clipboard") {
                    Button("Send iPhone clipboard to Mac", systemImage: "arrow.up.doc.on.clipboard") {
                        if let text = UIPasteboard.general.string { mac.sendClipboard(text); say("On the Mac's clipboard") }
                    }
                    Button("Copy Mac clipboard to iPhone", systemImage: "arrow.down.doc.on.clipboard") { mac.fetchClipboard() }
                }
                Button("Esc") { mac.key("esc") }
                Button("Return") { mac.key("return") }
                Button("Delete") { mac.key("delete") }
                Button("Select all  ⌘A") { mac.key("all") }
                Button("Find  ⌘F") { mac.key("find") }
                Button("Save  ⌘S") { mac.key("save") }
                Button("Redo  ⇧⌘Z") { mac.key("redo") }
                Divider()
                Button("New tab  ⌘T") { mac.key("newtab") }
                Button("Close tab  ⌘W") { mac.key("closetab") }
                Button("Back  ⌘[") { mac.key("back") }
                Button("Full screen") { mac.key("fullscreen") }
                Button("Show desktop") { mac.key("desktop") }
                Button("Quit app  ⌘Q", role: .destructive) { mac.key("quit") }
                Divider()
                Button("Previous track") { mac.key("previous") }
                Button("Next track") { mac.key("next") }
                Button("Brighter screen") { mac.key("brightup") }
                Button("Dimmer screen") { mac.key("brightdown") }
                Button("Lock screen") { mac.key("lock") }
                Divider()
                Button("Change pairing code") { codeText = ""; mac.code = "" }
            } label: {
                Image(systemName: "ellipsis")
                    .font(.system(size: 16, weight: .medium))
                    .foregroundStyle(Look.ink(scheme))
                    .frame(width: 48, height: 48)
                    .glass(24)
            }
            .accessibilityLabel("More Mac controls")
        }
        .frame(minHeight: 70)
    }

    private var statusText: String {
        switch mac.state {
        case .connected(let name): return name
        case .looking: return "Looking for your Mac on this Wi-Fi…"
        case .wrongCode: return "That code didn't match"
        case .noCode: return "Not paired yet"
        case .needsAccess: return "Paired. Allow it on your Mac (below)"
        }
    }

    private var dotColour: Color {
        if case .connected = mac.state { return Look.green(scheme) }
        return Look.mute(scheme).opacity(0.6)
    }

    // First time: the 6-digit code that mac/install.sh printed.
    private var pairing: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("On your Mac, run  bash ~/sony-tv/mac/install.sh  and type the code it shows.")
                .font(.system(size: 13))
                .foregroundStyle(Look.mute(scheme))
            HStack(spacing: 10) {
                TextField("6-digit code", text: $codeText)
                    .keyboardType(.numberPad)
                    .font(.system(size: 20, weight: .medium, design: .rounded))
                    .padding(.horizontal, 16)
                    .frame(height: 48)
                    .glass(24)
                Button {
                    haptic()
                    mac.code = String(codeText.filter(\.isNumber).prefix(6))
                } label: {
                    Text("Pair")
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(.white)
                        .frame(width: 84, height: 48)
                        .background(Capsule().fill(Look.green(scheme)))
                }
                .buttonStyle(Pressable())
                .disabled(codeText.filter(\.isNumber).count != 6)
                .opacity(codeText.filter(\.isNumber).count == 6 ? 1 : 0.5)
            }
        }
    }

    // Types on the Mac as you type here: letters go as you press them, ⌫ deletes there too, Return presses Return.
    // With ⌘ ⌥ ⌃ ⇧ held (the strip below), a letter goes as a shortcut instead.
    private var liveKeyboard: some View {
        HStack(spacing: 8) {
            Image(systemName: "keyboard").foregroundStyle(Look.green(scheme)).frame(width: 26)
            TextField(mods == 0 ? "Type on your Mac" : "Press a key for \(modNames)", text: $live)
                .focused($liveFocus)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .submitLabel(.return)
                .onSubmit {
                    mac.key("return")
                    skipStream = !live.isEmpty
                    live = ""
                    liveFocus = true
                }
                .onChange(of: live) { old, new in stream(from: old, to: new) }
            Button("Done") { typing = false; liveFocus = false; skipStream = !live.isEmpty; live = "" }
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(Look.ink(scheme))
        }
        .font(.system(size: 15))
        .padding(.horizontal, 12)
        .frame(height: 48)
        .glass(24)
    }

    private func stream(from old: String, to new: String) {
        if skipStream { skipStream = false; return }
        let common = zip(old, new).prefix { $0 == $1 }.count
        for _ in 0..<(old.count - common) { mac.keyCode(51) }          // ⌫ for what was removed
        let added = String(new.dropFirst(common))
        guard !added.isEmpty else { return }
        if mods != 0 {
            mac.chord(mods, added)
            mods = 0
            DispatchQueue.main.async { skipStream = true; live = old }   // a shortcut isn't text: keep the field as it was
        } else {
            mac.type(added)
        }
    }

    // What Spotify or Music is playing on the Mac, with previous, play/pause and next.
    private func playingStrip(_ now: MacPlaying) -> some View {
        HStack(spacing: 10) {
            let bundle = now.app == "Spotify" ? "com.spotify.client" : "com.apple.Music"
            if let icon = mac.icons[bundle] {
                Image(uiImage: icon).resizable().frame(width: 30, height: 30)
            } else {
                Image(systemName: "music.note").frame(width: 30, height: 30)
            }
            VStack(alignment: .leading, spacing: 1) {
                Text(now.title).font(.system(size: 14, weight: .medium)).lineLimit(1)
                Text(now.artist).font(.system(size: 12)).foregroundStyle(Look.mute(scheme)).lineLimit(1)
            }
            Spacer(minLength: 0)
            ForEach([("backward.fill", "previous"), (now.playing ? "pause.fill" : "play.fill", "play"),
                     ("forward.fill", "next")], id: \.1) { symbol, command in
                Button { haptic(); mac.key(command) } label: {
                    Image(systemName: symbol).font(.system(size: 15)).frame(width: 38, height: 38)
                }
                .buttonStyle(Pressable())
            }
        }
        .foregroundStyle(Look.ink(scheme))
        .padding(.leading, 12)
        .padding(.trailing, 4)
        .frame(height: 50)
        .glass(25)
    }

    // The Mac's open apps: tap one to bring it to the front.
    private var appRow: some View {
        ScrollView(.horizontal) {
            HStack(spacing: 10) {
                ForEach(mac.apps) { app in
                    Button {
                        haptic()
                        mac.openApp(app.bundle)
                        say(app.name)
                    } label: {
                        Group {
                            if let icon = mac.icons[app.bundle] {
                                Image(uiImage: icon).resizable()
                            } else {
                                Text(String(app.name.prefix(2)))
                                    .font(.system(size: 13, weight: .semibold))
                                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                                    .background(RoundedRectangle(cornerRadius: 10).fill(Look.ink(scheme).opacity(0.1)))
                            }
                        }
                        .frame(width: 40, height: 40)
                        .overlay(alignment: .bottom) {
                            if app.front { Circle().fill(Look.ink(scheme)).frame(width: 4, height: 4).offset(y: 6) }
                        }
                    }
                    .buttonStyle(Pressable())
                    .accessibilityLabel(app.name)
                    .contextMenu {
                        Button("Hide \(app.name)", systemImage: "eye.slash") { mac.hideApp(app.bundle) }
                        Button("Quit \(app.name)", systemImage: "xmark.circle") { mac.quitApp(app.bundle) }
                        Button("Force quit", systemImage: "exclamationmark.octagon", role: .destructive) {
                            mac.quitApp(app.bundle, force: true)
                        }
                    }
                }
            }
            .padding(.vertical, 6)
            .padding(.horizontal, 2)
        }
        .scrollIndicators(.hidden)
        .frame(height: 52)
    }

    // esc · ⌘ ⌥ ⌃ ⇧ (sticky) · tab · ← →
    private var modifierStrip: some View {
        HStack(spacing: 6) {
            stripKey("esc") { send(53) }
            ForEach([("⌘", Self.cmd), ("⌥", Self.opt), ("⌃", Self.ctrl), ("⇧", Self.shift)], id: \.0) { label, bit in
                stripKey(label, on: mods & bit != 0) { mods ^= bit }
            }
            stripKey("tab") { send(48) }
            stripKey("←") { send(123) }
            stripKey("→") { send(124) }
        }
    }

    private var modNames: String {
        [("⌘", Self.cmd), ("⌥", Self.opt), ("⌃", Self.ctrl), ("⇧", Self.shift)].filter { mods & $0.1 != 0 }.map(\.0).joined()
    }

    private func send(_ code: Int) {
        mac.keyCode(code, flags: mods)
        mods = 0
    }

    private func stripKey(_ label: String, on: Bool = false, action: @escaping () -> Void) -> some View {
        Button { haptic(); action() } label: {
            Text(label)
                .font(.system(size: 14, weight: on ? .semibold : .regular))
                .foregroundStyle(on ? Color.black.opacity(0.85) : Look.ink(scheme))
                .frame(maxWidth: .infinity)
                .frame(height: 36)
                .background(RoundedRectangle(cornerRadius: 11, style: .continuous)
                    .fill(on ? Look.green(scheme) : Look.ink(scheme).opacity(0.07)))
        }
        .buttonStyle(Pressable())
        .accessibilityAddTraits(on ? .isSelected : [])
    }

    private var padLabel: some View {
        Text(hint ?? "Trackpad")
            .font(.system(size: 13, weight: .medium))
            .foregroundStyle(.white.opacity(0.75))
            .padding(.horizontal, 14)
            .frame(height: 30)
            .background(Capsule().fill(.white.opacity(0.08)))
            .padding(.top, 14)
            .allowsHitTesting(false)
            .animation(.snappy, value: hint)
    }

    @ViewBuilder private var padHint: some View {
        if uses < 6 {
            Text("Tap to click · 2 fingers: scroll, tap to right-click, pinch to zoom · 3 fingers: swipe for Mission Control and desktops · hold to drag")
                .font(.system(size: 11))
                .multilineTextAlignment(.center)
                .foregroundStyle(.white.opacity(0.45))
                .padding(.horizontal, 24)
                .padding(.bottom, 16)
                .allowsHitTesting(false)
        }
    }

    // Two rows of the shortcuts used most, then volume.
    private var keys: some View {
        VStack(spacing: 10) {
            HStack(spacing: 0) {
                key("doc.on.doc", "Copy", "copy")
                key("scissors", "Cut", "cut")
                key("doc.on.clipboard", "Paste", "paste")
                key("arrow.uturn.backward", "Undo", "undo")
                key("magnifyingglass", "Spotlight", "spotlight")
            }
            HStack(spacing: 0) {
                key("rectangle.3.group", "Mission", "missioncontrol")
                key("square.on.square", "Switch app", "switch")
                key("camera.viewfinder", "Screenshot", "screenshot")
                key("playpause.fill", "Play", "play")
                key("speaker.slash.fill", "Mute", "mute")
            }
            HStack(spacing: 12) {
                RepeatKey(symbol: "speaker.wave.1.fill") { mac.key("voldown") }
                if mac.volume != nil {
                    VStack(spacing: 2) {
                        Text(mac.muted ? "Muted" : "Mac volume \(volumeDrag)").font(.system(size: 11))
                            .foregroundStyle(Look.mute(scheme)).monospacedDigit()
                        DotMeter(value: $volumeDrag, range: 0...100, dot: 3, gap: 4, color: Look.ink(scheme)) {}
                            .frame(height: 22)
                            .onChange(of: volumeDrag) { _, now in if now != mac.volume { mac.setVolume(now) } }
                    }
                    .frame(maxWidth: .infinity)
                    .onChange(of: mac.volume) { _, now in if let now, now != volumeDrag { volumeDrag = now } }
                    .onAppear { volumeDrag = mac.volume ?? 50 }
                } else {
                    Text("Mac volume").font(.system(size: 13)).foregroundStyle(Look.mute(scheme)).frame(maxWidth: .infinity)
                }
                RepeatKey(symbol: "speaker.wave.3.fill") { mac.key("volup") }
            }
            .padding(6)
            .glass(31)
        }
        .padding(.bottom, 4)
    }

    private func key(_ symbol: String, _ title: String, _ command: String) -> some View {
        Button {
            haptic()
            mac.key(command)
            mods = 0
            say(title)
        } label: {
            VStack(spacing: 5) {
                Image(systemName: symbol)
                    .font(.system(size: 16, weight: .medium))
                    .frame(width: 48, height: 48)
                    .glass(24)
                Text(title).font(.system(size: 11)).foregroundStyle(Look.mute(scheme)).lineLimit(1)
            }
            .foregroundStyle(Look.ink(scheme))
            .frame(maxWidth: .infinity)
        }
        .buttonStyle(Pressable())
        .accessibilityLabel(title)
    }

    private func say(_ text: String) {
        uses += 1
        hintTask?.cancel()
        withAnimation(.snappy) { hint = text }
        hintTask = Task {
            try? await Task.sleep(nanoseconds: 1_100_000_000)
            if !Task.isCancelled { withAnimation(.snappy) { hint = nil } }
        }
    }
}

// A round button that repeats while held (for volume).
private struct RepeatKey: View {
    let symbol: String
    let action: () -> Void
    @State private var timer: Timer?
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        Image(systemName: symbol)
            .font(.system(size: 16, weight: .medium))
            .foregroundStyle(Look.chipInk(scheme))
            .frame(width: 52, height: 52)
            .background(Circle().fill(Look.chip(scheme)))
            .onLongPressGesture(minimumDuration: 10, maximumDistance: 40, perform: {}, onPressingChanged: { pressing in
                timer?.invalidate()
                timer = nil
                guard pressing else { return }
                haptic()
                action()
                timer = Timer.scheduledTimer(withTimeInterval: 0.18, repeats: true) { _ in
                    MainActor.assumeIsolated { action() }
                }
            })
    }
}

// MARK: - The trackpad itself (UIKit, for real multi-finger touches)
//
// Follows your Mac's own trackpad settings (tracking speed, natural scrolling, three-finger drag, which
// swipes use three or four fingers, look up, Launchpad pinch), read by the helper:
//   1 finger: move · tap: click · tap then touch and move: drag · touch and hold, then move: drag
//   2 fingers: scroll with momentum and rubber-banding · tap: right-click · pinch: zoom
//   3 / 4 fingers: swipe between desktops, up for Mission Control, down for App Exposé (as set on the Mac)
//   3 fingers with three-finger drag on: drag · 3-finger tap: look up (if on)
//   thumb and three fingers: pinch for Launchpad, spread to show the desktop

struct MacPad: UIViewRepresentable {
    let link: MacLink
    let did: (String) -> Void

    func makeUIView(context: Context) -> PadView {
        let view = PadView()
        view.link = link
        view.did = did
        return view
    }

    func updateUIView(_ view: PadView, context: Context) {
        view.link = link
        view.did = did
    }
}

@MainActor
final class PadView: UIView {
    weak var link: MacLink?
    var did: ((String) -> Void)?

    private enum Mode { case idle, point, drag, scroll, pinch, swipe, threeDrag, done }
    private var mode = Mode.idle
    private var touching = Set<UITouch>()
    private var mostFingers = 0
    private var began = Date()
    private var travelled: CGFloat = 0
    private var lastCentre = CGPoint.zero
    private var startSpread: CGFloat = 0
    private var pinchSteps = 0
    private var swipeTravel = CGPoint.zero
    private var holdTimer: Timer?
    private var lastTap = Date.distantPast
    private var lastTapPoint = CGPoint.zero
    private var tapDragArmed = false
    // Scrolling: smoothed speed (points a second) for the glide after the fingers lift.
    private var velocity = CGPoint.zero
    private var lastScrollTime = Date()
    private var glide: CADisplayLink?
    private var scrollFirst = false
    private let tap = UIImpactFeedbackGenerator(style: .light)
    private let thud = UIImpactFeedbackGenerator(style: .medium)

    private var settings: TrackpadSettings { link?.settings ?? TrackpadSettings() }

    override init(frame: CGRect) {
        super.init(frame: frame)
        isMultipleTouchEnabled = true
        backgroundColor = .clear
        isAccessibilityElement = true
        accessibilityLabel = "Trackpad for your Mac"
        accessibilityTraits = .allowsDirectInteraction
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    private var points: [CGPoint] { touching.map { $0.location(in: self) } }

    private func centre() -> CGPoint {
        let p = points
        guard !p.isEmpty else { return .zero }
        return CGPoint(x: p.map(\.x).reduce(0, +) / CGFloat(p.count), y: p.map(\.y).reduce(0, +) / CGFloat(p.count))
    }

    // Average distance of the fingers from their centre (works for 2 to 5 fingers).
    private func spread() -> CGFloat {
        let p = points, c = centre()
        guard p.count >= 2 else { return 0 }
        return p.map { hypot($0.x - c.x, $0.y - c.y) }.reduce(0, +) / CGFloat(p.count)
    }

    // MARK: Touches

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) {
        if glide != nil { stopGlide(ended: true) }     // a finger on the pad stops the glide, as on a Mac
        if touching.isEmpty {
            mode = .idle
            mostFingers = 0
            began = Date()
            travelled = 0
            swipeTravel = .zero
            pinchSteps = 0
            velocity = .zero
            let at = touches.first?.location(in: self) ?? .zero
            // Tap, then touch again soon after near the same place: this touch drags.
            tapDragArmed = touches.count == 1 && Date().timeIntervalSince(lastTap) < 0.32
                && hypot(at.x - lastTapPoint.x, at.y - lastTapPoint.y) < 60
        }
        touching.formUnion(touches)
        mostFingers = max(mostFingers, touching.count)
        if touching.count > 1 { tapDragArmed = false }
        lastCentre = centre()
        startSpread = spread()
        holdTimer?.invalidate()
        // One finger held still: like pressing the trackpad down, then moving drags.
        if touching.count == 1 && mode == .idle {
            holdTimer = Timer.scheduledTimer(withTimeInterval: 0.5, repeats: false) { [weak self] _ in
                MainActor.assumeIsolated {
                    guard let self, self.touching.count == 1, self.travelled < 8, self.mode == .idle else { return }
                    self.mode = .drag
                    self.link?.down()
                    self.thud.impactOccurred()
                    self.did?("Dragging")
                }
            }
        }
    }

    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent?) {
        let now = centre()
        let d = CGPoint(x: now.x - lastCentre.x, y: now.y - lastCentre.y)
        lastCentre = now
        let step = hypot(d.x, d.y)
        travelled += step
        let fingers = touching.count

        switch fingers {
        case 1:
            if mode == .idle, travelled > 3 {
                mode = tapDragArmed ? .drag : .point
                if mode == .drag { link?.down() }
            }
            guard mode == .point || mode == .drag else { return }
            movePointer(d, step: step)
        case 2:
            if mode == .idle || mode == .point {
                let pinch = abs(spread() - startSpread)
                if settings.pinch && pinch > 18 && pinch > travelled * 0.7 { mode = .pinch }
                else if travelled > 4 { mode = .scroll; scrollBegan() }
            }
            if mode == .scroll { scroll(d) }
            else if mode == .pinch { pinchZoom() }
        case 3 where settings.threeFingerDrag:
            if mode != .threeDrag {
                guard travelled > 4, mode == .idle || mode == .point else { return }
                mode = .threeDrag
                link?.down()
            }
            movePointer(d, step: step)
        default:
            guard fingers >= 3, mode != .done else { return }
            if fingers >= 4 && settings.launchpad && startSpread > 0 {
                let ratio = spread() / startSpread
                if ratio < 0.7 { act("launchpad", "Launchpad"); return }
                if ratio > 1.35 { act("desktop", "Show desktop"); return }
            }
            mode = .swipe
            swipeTravel.x += d.x
            swipeTravel.y += d.y
            guard max(abs(swipeTravel.x), abs(swipeTravel.y)) > 45 else { return }
            swipe(fingers: fingers)
        }
    }

    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent?) {
        touching.subtract(touches)
        lastCentre = centre()
        startSpread = spread()
        guard touching.isEmpty else { return }
        holdTimer?.invalidate()
        let quick = Date().timeIntervalSince(began) < 0.3 && travelled < 10
        switch mode {
        case .drag, .threeDrag:
            link?.up()
        case .scroll:
            link?.scroll(0, 0, phase: 4)
            let fresh = Date().timeIntervalSince(lastScrollTime) < 0.06
            if fresh && hypot(velocity.x, velocity.y) > 120 { startGlide() }
        case .idle where quick:
            switch mostFingers {
            case 1:
                link?.click()
                tap.impactOccurred()
                lastTap = Date()
                lastTapPoint = touches.first?.location(in: self) ?? .zero
            case 2 where settings.rightClick:
                link?.rightClick(); tap.impactOccurred(); did?("Right-click")
            case 3 where settings.lookUp:
                act("lookup", "Look up")
            default: break
            }
        default: break
        }
        mode = .idle
        tapDragArmed = false
    }

    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent?) {
        if mode == .drag || mode == .threeDrag { link?.up() }
        if mode == .scroll { link?.scroll(0, 0, phase: 8) }
        touching.subtract(touches)
        if touching.isEmpty { mode = .idle; holdTimer?.invalidate() }
    }

    // MARK: Pointer

    // Your Mac's tracking speed, with acceleration: slow moves are precise, quick flicks go far.
    private func movePointer(_ d: CGPoint, step: CGFloat) {
        let base = 0.7 + 0.5 * CGFloat(settings.speed)
        let gain = base * (1 + min(step * 0.1, 2.5))
        link?.move(Double(d.x * gain), Double(d.y * gain))
    }

    // MARK: Scrolling

    private func scrollBegan() {
        lastScrollTime = Date()
        velocity = .zero
        scrollFirst = true
    }

    private func scroll(_ d: CGPoint) {
        // Natural scrolling: the page follows your fingers.
        let sign: CGFloat = settings.natural ? 1 : -1
        let gain: CGFloat = 1.4 + min(hypot(d.x, d.y) * 0.05, 1.2)
        let out = CGPoint(x: d.x * gain * sign, y: d.y * gain * sign)
        let dt = max(Date().timeIntervalSince(lastScrollTime), 1.0 / 240)
        lastScrollTime = Date()
        let v = CGPoint(x: out.x / dt, y: out.y / dt)
        velocity = CGPoint(x: velocity.x * 0.4 + v.x * 0.6, y: velocity.y * 0.4 + v.y * 0.6)
        link?.scroll(Double(out.x), Double(out.y), phase: scrollFirst ? 1 : 2)
        scrollFirst = false
    }

    // After a flick the page keeps moving and slows down; the Mac sees it as trackpad momentum.
    private func startGlide() {
        stopGlide(ended: false)
        let display = CADisplayLink(target: self, selector: #selector(glideStep(_:)))
        display.add(to: .main, forMode: .common)
        glide = display
        glideFirst = true
    }

    private var glideFirst = true

    @objc private func glideStep(_ display: CADisplayLink) {
        let dt = max(display.targetTimestamp - display.timestamp, 1.0 / 120)
        let decay = pow(0.95, CGFloat(dt * 60))
        velocity = CGPoint(x: velocity.x * decay, y: velocity.y * decay)
        guard hypot(velocity.x, velocity.y) > 15 else { stopGlide(ended: true); return }
        link?.scroll(Double(velocity.x * CGFloat(dt)), Double(velocity.y * CGFloat(dt)), momentum: glideFirst ? 1 : 2)
        glideFirst = false
    }

    private func stopGlide(ended: Bool) {
        if glide != nil, ended, !glideFirst { link?.scroll(0, 0, momentum: 3) }
        glide?.invalidate()
        glide = nil
    }

    // MARK: Pinch and swipes

    // One zoom step (⌘+ or ⌘−) for each bit the fingers spread or close.
    private func pinchZoom() {
        let steps = Int((spread() - startSpread) / 28)
        while pinchSteps < steps { pinchSteps += 1; link?.key("zoomin"); tap.impactOccurred(); did?("Zoom in") }
        while pinchSteps > steps { pinchSteps -= 1; link?.key("zoomout"); tap.impactOccurred(); did?("Zoom out") }
    }

    // What a three- or four-finger swipe does, as set in the Mac's Trackpad settings.
    private func swipe(fingers: Int) {
        let s = settings
        let horizontal = abs(swipeTravel.x) > abs(swipeTravel.y)
        let setting = horizontal ? (fingers == 3 ? s.horizontal3 : s.horizontal4) : (fingers == 3 ? s.vertical3 : s.vertical4)
        if horizontal {
            switch setting {
            case 2:   // fingers to the left: the desktop to the right, as on a Mac
                swipeTravel.x < 0 ? act("spaceright", "Next desktop") : act("spaceleft", "Previous desktop")
            case 1:
                swipeTravel.x > 0 ? act("back", "Back") : act("forward", "Forward")
            default: mode = .done
            }
        } else {
            guard setting == 2 else { mode = .done; return }
            if swipeTravel.y < 0 { act("missioncontrol", "Mission Control") }
            else if s.appExpose { act("appwindows", "App windows") }
            else { mode = .done }
        }
    }

    private func act(_ command: String, _ title: String) {
        link?.key(command)
        thud.impactOccurred()
        did?(title)
        mode = .done
    }
}
