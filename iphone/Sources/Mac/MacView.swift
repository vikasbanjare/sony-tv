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
    @State private var typed = ""
    @State private var hint: String?
    @State private var hintTask: Task<Void, Never>?
    @AppStorage("macPadUses") private var uses = 0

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
            MacPad(link: mac, did: say)
                .overlay(alignment: .top) { padLabel }
                .overlay(alignment: .bottom) { padHint }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(RoundedRectangle(cornerRadius: 34, style: .continuous)
                    .fill(LinearGradient(colors: Look.pad(scheme), startPoint: .top, endPoint: .bottom)))
                .overlay(RoundedRectangle(cornerRadius: 34, style: .continuous).stroke(Look.edge(scheme), lineWidth: 1))
                .clipShape(RoundedRectangle(cornerRadius: 34, style: .continuous))
            keys
        }
        .padding(.horizontal, 20)
        .padding(.top, 6)
        .task { mac.start() }
        .onChange(of: phase) { _, now in
            if now == .active { mac.restart() }
            if now == .background { mac.stop() }
        }
        .alert("Type on your Mac", isPresented: $typing) {
            TextField("Text", text: $typed)
            Button("Cancel", role: .cancel) { typed = "" }
            Button("Send") { mac.type(typed); typed = "" }
            Button("Send + Return") { mac.type(typed + "\n"); typed = "" }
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
            SoftCircle(symbol: "keyboard", size: 48) { typing = true }
                .accessibilityLabel("Type on your Mac")
            Menu {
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
                Text("Mac volume").font(.system(size: 13)).foregroundStyle(Look.mute(scheme)).frame(maxWidth: .infinity)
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

    private enum Mode { case idle, point, drag, scroll, pinch, swipe, done }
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
    private var glide: CADisplayLink?
    private var velocity = CGPoint.zero
    private var lastMoveTime = Date()
    private let tap = UIImpactFeedbackGenerator(style: .light)
    private let thud = UIImpactFeedbackGenerator(style: .medium)

    override init(frame: CGRect) {
        super.init(frame: frame)
        isMultipleTouchEnabled = true
        backgroundColor = .clear
        isAccessibilityElement = true
        accessibilityLabel = "Trackpad for your Mac"
        accessibilityTraits = .allowsDirectInteraction
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    private func centre() -> CGPoint {
        let points = touching.map { $0.location(in: self) }
        guard !points.isEmpty else { return .zero }
        return CGPoint(x: points.map(\.x).reduce(0, +) / CGFloat(points.count),
                       y: points.map(\.y).reduce(0, +) / CGFloat(points.count))
    }

    private func spread() -> CGFloat {
        let points = touching.map { $0.location(in: self) }
        guard points.count >= 2 else { return 0 }
        return hypot(points[0].x - points[1].x, points[0].y - points[1].y)
    }

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) {
        stopGlide()
        if touching.isEmpty {
            mode = .idle
            mostFingers = 0
            began = Date()
            travelled = 0
            swipeTravel = .zero
            pinchSteps = 0
        }
        touching.formUnion(touches)
        mostFingers = max(mostFingers, touching.count)
        lastCentre = centre()
        startSpread = spread()
        holdTimer?.invalidate()
        // One finger held still: pick up for dragging.
        if touching.count == 1 && mode == .idle {
            holdTimer = Timer.scheduledTimer(withTimeInterval: 0.45, repeats: false) { [weak self] _ in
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

        if fingers == 1 {
            if mode == .idle, travelled > 3 { mode = .point }
            guard mode == .point || mode == .drag else { return }
            // Faster finger, further pointer, as on a trackpad.
            let gain = 1.6 + min(step * 0.16, 3.2)
            link?.move(Double(d.x * gain), Double(d.y * gain))
        } else if fingers == 2 {
            let pinch = spread() - startSpread
            if mode == .idle || mode == .point {
                if abs(pinch) > 24 && abs(pinch) > travelled * 0.8 { mode = .pinch }
                else if travelled > 6 { mode = .scroll }
            }
            if mode == .scroll {
                let dt = max(Date().timeIntervalSince(lastMoveTime), 1.0 / 120)
                lastMoveTime = Date()
                velocity = CGPoint(x: d.x * 2.4 / dt, y: d.y * 2.4 / dt)
                link?.scroll(Double(d.x * 2.4), Double(d.y * 2.4))
            } else if mode == .pinch {
                // One zoom step for each 60 points the fingers spread or close.
                let steps = Int(pinch / 60)
                while pinchSteps < steps { pinchSteps += 1; link?.key("zoomin"); tap.impactOccurred(); did?("Zoom in") }
                while pinchSteps > steps { pinchSteps -= 1; link?.key("zoomout"); tap.impactOccurred(); did?("Zoom out") }
            }
        } else if fingers >= 3, mode != .done {
            mode = .swipe
            swipeTravel.x += d.x
            swipeTravel.y += d.y
            guard max(abs(swipeTravel.x), abs(swipeTravel.y)) > 50 else { return }
            let (command, title): (String, String)
            if abs(swipeTravel.y) > abs(swipeTravel.x) {
                (command, title) = swipeTravel.y < 0 ? ("missioncontrol", "Mission Control") : ("appwindows", "App windows")
            } else {
                (command, title) = swipeTravel.x < 0 ? ("spaceright", "Next desktop") : ("spaceleft", "Previous desktop")
            }
            link?.key(command)
            thud.impactOccurred()
            did?(title)
            mode = .done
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
        case .drag:
            link?.up()
            tap.impactOccurred()
        case .scroll:
            if hypot(velocity.x, velocity.y) > 300, Date().timeIntervalSince(lastMoveTime) < 0.05 { startGlide() }
        case .idle where quick:
            if mostFingers == 1 { link?.click(); tap.impactOccurred() }
            else if mostFingers == 2 { link?.rightClick(); tap.impactOccurred(); did?("Right-click") }
        default: break
        }
        mode = .idle
    }

    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent?) {
        if mode == .drag { link?.up() }
        touching.subtract(touches)
        if touching.isEmpty { mode = .idle; holdTimer?.invalidate() }
    }

    // A flick keeps scrolling and slows down, like a trackpad.
    private func startGlide() {
        stopGlide()
        let link = CADisplayLink(target: self, selector: #selector(glideStep))
        link.add(to: .main, forMode: .common)
        glide = link
    }

    @objc private func glideStep() {
        velocity.x *= 0.94
        velocity.y *= 0.94
        guard hypot(velocity.x, velocity.y) > 20 else { stopGlide(); return }
        link?.scroll(Double(velocity.x / 60), Double(velocity.y / 60))
    }

    private func stopGlide() {
        glide?.invalidate()
        glide = nil
    }
}
