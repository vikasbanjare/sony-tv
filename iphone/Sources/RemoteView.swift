import SwiftUI
import UIKit

// The remote, in Apple's own style: a large title and Power, your apps, the touch pad (swipe to move,
// tap for OK), a row of glass buttons (Back, Home, playback, More), then the volume. Remote and Lights
// are tabs in the system tab bar, which is Liquid Glass on iOS 26.
@MainActor
struct RemoteView: View {
    @EnvironmentObject private var tv: Bravia
    @Environment(\.scenePhase) private var phase
    @Environment(\.colorScheme) private var scheme
    @State private var showSetup = false
    @State private var showKeyboard = false
    // Your arrangement of the apps row: packages moved to the front (in order) and packages hidden.
    @AppStorage("appsFront") private var front = ""
    @AppStorage("appsHidden") private var hidden = ""

    var body: some View {
        // Apple's own tab bar: on iOS 26 it is Liquid Glass and floats over the page.
        TabView {
            Tab("Remote", systemImage: "appletvremote.gen4.fill") { remote }
            Tab("Lights", systemImage: "lightbulb.2.fill") { LightsView(showsBack: false) }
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

    // The plain system page; the pad is a card on it and every control floats on it as glass.
    private var remote: some View {
        ZStack {
            DotPage()
            VStack(spacing: 16) {
                header
                if case .failed(let text) = tv.state {
                    Text(text)
                        .font(.footnote)
                        .foregroundStyle(Theme.softGrey(scheme))
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                if !rowApps.isEmpty { appsRow }
                Clickpad { tv.press($0) }
                    .frame(maxWidth: .infinity, maxHeight: 340)
                    .frame(maxHeight: .infinity)
                buttons
                volume
            }
            .padding(.horizontal, 20)
            .padding(.top, 6)
            .padding(.bottom, 12)

            if let notice = tv.notice {
                VStack {
                    Spacer()
                    Text(notice)
                        .font(.footnote)
                        .foregroundStyle(Theme.softText(scheme))
                        .multilineTextAlignment(.center)
                        .padding(.horizontal, 16)
                        .padding(.vertical, 12)
                        .glass(18)
                        .padding(.horizontal, 24)
                        .padding(.bottom, 90)
                }
                .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
        .animation(.spring(response: 0.35, dampingFraction: 0.85), value: tv.notice)
    }

    // A large title like Apple's own apps, the TV's state under it (tap for settings), and Power.
    private var header: some View {
        HStack(alignment: .center, spacing: 10) {
            Button { showSetup = true } label: {
                VStack(alignment: .leading, spacing: 1) {
                    HStack(spacing: 6) {
                        Circle().fill(tv.state == .on ? Theme.green : Theme.softGrey(scheme)).frame(width: 7, height: 7)
                        Text("TV " + statusText.lowercased()).font(.subheadline).foregroundStyle(Theme.softGrey(scheme))
                    }
                    Text("BRAVIA").font(.largeTitle.bold()).foregroundStyle(Theme.softText(scheme))
                }
            }
            .buttonStyle(.plain)
            Spacer()
            SoftCircle(symbol: "power", size: 48, tint: tv.state == .on ? Theme.green : nil) { tv.power() }
                .accessibilityLabel("Power")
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

    // Back, Home, rewind / play-pause / forward, Mute and More: one row of glass.
    private var buttons: some View {
        GlassRow {
            HStack(spacing: 10) {
                SoftCircle(symbol: "chevron.left", size: 54) { tv.press(.back) }
                    .accessibilityLabel("Back")
                SoftCircle(symbol: "house", size: 54) { tv.press(.home) }
                    .accessibilityLabel("Home")
                HStack(spacing: 0) {
                    RepeatButton(symbol: "backward.fill", width: 40, height: 54) { tv.press(.rewind) }
                    Button {
                        haptic(.medium)
                        tv.playPause()
                    } label: {
                        Image(systemName: tv.playing ? "pause.fill" : "play.fill")
                            .font(.system(size: 18))
                            .foregroundStyle(Theme.softText(scheme))
                            .frame(width: 40, height: 54)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(Pressable())
                    RepeatButton(symbol: "forward.fill", width: 40, height: 54) { tv.press(.forward) }
                }
                .padding(.horizontal, 6)
                .glass(27)
                .frame(maxWidth: .infinity)
                moreMenu
            }
        }
    }

    // Volume in one glass capsule: mute, − (hold to repeat), slide anywhere, the level, +.
    private var volume: some View {
        let value = tv.volume
        return HStack(spacing: 4) {
            Button {
                haptic()
                tv.press(.mute)
            } label: {
                Image(systemName: tv.muted ? "speaker.slash.fill" : "speaker.wave.2.fill")
                    .font(.system(size: 15))
                    .foregroundStyle(tv.muted ? Theme.green : Theme.softGrey(scheme))
                    .frame(width: 40, height: 56)
                    .contentShape(Rectangle())
            }
            .buttonStyle(Pressable())
            .accessibilityLabel(tv.muted ? "Unmute" : "Mute")
            RepeatButton(symbol: "minus", width: 36, height: 56) { tv.stepVolume(-1) }
            SoftSlider(value: Binding(get: { tv.volume ?? 0 }, set: { tv.setVolume($0) }))
                .opacity(value == nil ? 0.4 : 1)
                .disabled(value == nil)
            Text(value.map { "\($0)" } ?? "--")
                .font(.system(size: 16, weight: .semibold))
                .monospacedDigit()
                .foregroundStyle(Theme.softText(scheme))
                .contentTransition(.numericText())
                .animation(.snappy, value: value)
                .frame(width: 30)
            RepeatButton(symbol: "plus", width: 36, height: 56) { tv.stepVolume(1) }
        }
        .padding(.horizontal, 8)
        .glass(28)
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

    // Your TV apps in one row: swipe sideways, tap to open. Icons snap into place and fade at the edges.
    private var appsRow: some View {
        ScrollView(.horizontal) {
            LazyHStack(spacing: 16) {
                ForEach(rowApps) { app in
                    Button {
                        haptic(.medium)
                        tv.open(app)
                    } label: {
                        VStack(spacing: 6) {
                            AppIcon(app: app, data: tv.logos[app.package], size: 54)
                                .shadow(color: .black.opacity(0.06), radius: 1, y: 1)
                                .shadow(color: Color(hex: app.background).opacity(0.35), radius: 8, y: 5)
                            Text(app.title)
                                .font(.system(size: 11))
                                .foregroundStyle(Theme.softText(scheme).opacity(0.75))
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
        .mask {
            LinearGradient(stops: [.init(color: .clear, location: 0), .init(color: .black, location: 0.05),
                                   .init(color: .black, location: 0.95), .init(color: .clear, location: 1)],
                           startPoint: .leading, endPoint: .trailing)
        }
        .frame(height: 88)
    }

    private var moreMenu: some View {
        Menu {
            Section {
                Button { tv.press(.input) } label: { Label("Input", systemImage: "rectangle.on.rectangle") }
                Button { tv.press(.options) } label: { Label("TV Options", systemImage: "slider.horizontal.3") }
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
                .font(.system(size: 18, weight: .medium))
                .foregroundStyle(Theme.softText(scheme))
                .frame(width: 54, height: 54)
                .glass(27)
        }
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
            .soft(Theme.radius)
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
