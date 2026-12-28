import Foundation
import Network
import UIKit

struct MacApp: Identifiable, Hashable {
    let bundle: String
    let name: String
    let front: Bool
    var id: String { bundle }
}

struct MacPlaying: Equatable {
    let app: String
    let title: String
    let artist: String
    let playing: Bool
}

// Talks to the Mac helper (mac/TVRemoteMac.swift) on the same Wi-Fi: finds it by Bonjour
// ("_tvmac._udp"), then sends one short text message per packet, each starting with the pairing code.
@MainActor
final class MacLink: ObservableObject {
    enum State: Equatable { case looking, connected(String), wrongCode, noCode, needsAccess }

    @Published private(set) var state: State = .noCode
    @Published private(set) var macName = ""
    // Your Mac's trackpad settings, as the helper reads them (System Settings → Trackpad).
    @Published private(set) var settings = TrackpadSettings()
    // The Mac's open apps (with their icons) and what Spotify or Music is playing.
    @Published private(set) var apps: [MacApp] = []
    @Published private(set) var icons: [String: UIImage] = [:]
    @Published private(set) var playing: MacPlaying?
    // The Mac's volume (0-100) and mute, as it reports them; and its clipboard when asked for.
    @Published private(set) var volume: Int?
    @Published private(set) var muted = false
    @Published var clipboard: String?
    private var volumeHold = Date.distantPast   // ignore reports for a moment after the slider moves
    private var asked: Set<String> = []

    private var browser: NWBrowser?
    private var connection: NWConnection?
    private var pinger: Task<Void, Never>?
    private var lastAnswer = Date.distantPast

    var code: String {
        get { UserDefaults.standard.string(forKey: "macCode") ?? "" }
        set {
            UserDefaults.standard.set(newValue, forKey: "macCode")
            restart()
        }
    }

    func start() {
        guard browser == nil else { return }
        guard code.count == 6 else { state = .noCode; return }
        state = .looking
        let browser = NWBrowser(for: .bonjour(type: "_tvmac._udp", domain: nil), using: .udp)
        browser.browseResultsChangedHandler = { [weak self] results, _ in
            MainActor.assumeIsolated {
                guard let self, self.connection == nil, let first = results.first else { return }
                if case .service(let name, _, _, _) = first.endpoint { self.macName = name }
                self.connect(first.endpoint)
            }
        }
        browser.start(queue: .main)
        self.browser = browser
    }

    func stop() {
        pinger?.cancel()
        pinger = nil
        connection?.cancel()
        connection = nil
        browser?.cancel()
        browser = nil
    }

    func restart() {
        stop()
        start()
    }

    private func connect(_ endpoint: NWEndpoint) {
        let connection = NWConnection(to: endpoint, using: .udp)
        connection.stateUpdateHandler = { [weak self] state in
            MainActor.assumeIsolated {
                switch state {
                case .failed, .cancelled:
                    if self?.connection === connection { self?.connection = nil; self?.state = .looking }
                default: break
                }
            }
        }
        connection.start(queue: .main)
        self.connection = connection
        receive(on: connection)
        // "hi" every 2 s: the Mac answers "ok" (or "badcode"), which shows here as connected.
        pinger = Task { [weak self] in
            var tick = 0
            while !Task.isCancelled {
                self?.send("hi")
                if tick % 2 == 0 { self?.send("np"); self?.send("vol") }
                if tick % 3 == 0 { self?.send("apps") }
                tick += 1
                try? await Task.sleep(nanoseconds: 2_000_000_000)
                guard let self else { return }
                if case .connected = self.state, Date().timeIntervalSince(self.lastAnswer) > 5 { self.state = .looking }
            }
        }
    }

    private func receive(on connection: NWConnection) {
        connection.receiveMessage { [weak self] data, _, _, error in
            MainActor.assumeIsolated {
                guard let self else { return }
                if let data, let text = String(data: data, encoding: .utf8) {
                    self.lastAnswer = Date()
                    if self.answered(text) {
                        if error == nil, self.connection === connection { self.receive(on: connection) }
                        return
                    }
                    let words = text.split(separator: " ").map(String.init)
                    switch words.first {
                    case "ok": self.state = .connected(self.macName.isEmpty ? "your Mac" : self.macName)
                    case "noaccess": self.state = .needsAccess
                    default: self.state = .wrongCode
                    }
                    if words.count > 1 {
                        let read = TrackpadSettings(words.dropFirst())
                        if read != self.settings { self.settings = read }
                    }
                }
                if error == nil, self.connection === connection { self.receive(on: connection) }
            }
        }
    }

    // Answers that aren't "ok": the open apps, an icon, what's playing. True when it was one of those.
    private func answered(_ text: String) -> Bool {
        if text.hasPrefix("apps\n") || text == "apps" {
            let list = text.split(separator: "\n").dropFirst().compactMap { line -> MacApp? in
                let f = line.split(separator: "\t", omittingEmptySubsequences: false).map(String.init)
                return f.count == 3 ? MacApp(bundle: f[0], name: f[1], front: f[2] == "1") : nil
            }
            if list != apps { apps = list }
            for app in list where !asked.contains(app.bundle) {
                asked.insert(app.bundle)
                send("icon " + app.bundle)
            }
            return true
        }
        if text.hasPrefix("icon ") {
            let f = text.split(separator: " ", maxSplits: 2).map(String.init)
            if f.count == 3, let data = Data(base64Encoded: f[2]), let image = UIImage(data: data, scale: 2) {
                icons[f[1]] = image
            }
            return true
        }
        if text.hasPrefix("vol") {
            let f = text.split(separator: " ").dropFirst()
            if Date() > volumeHold, let level = f.first.flatMap({ Int($0) }) {
                volume = level
                muted = f.dropFirst().first == "1"
            }
            return true
        }
        if text.hasPrefix("clip") {
            clipboard = String(text.dropFirst(5)).removingPercentEncoding ?? ""
            return true
        }
        if text.hasPrefix("np\t") || text == "np" {
            let f = text.split(separator: "\t", omittingEmptySubsequences: false).dropFirst().map(String.init)
            let now = f.count >= 4 ? MacPlaying(app: f[0], title: f[1], artist: f[2], playing: f[3] == "playing") : nil
            if now != playing { playing = now }
            return true
        }
        return false
    }

    // MARK: Commands

    func openApp(_ bundle: String) { send("open " + bundle) }
    func quitApp(_ bundle: String, force: Bool = false) { send((force ? "forcequit " : "quit ") + bundle); later { self.send("apps") } }
    func hideApp(_ bundle: String) { send("hide " + bundle) }
    func setVolume(_ level: Int) {
        volume = level
        muted = false
        volumeHold = Date().addingTimeInterval(1.5)
        send("setvol \(level)")
    }
    func sendClipboard(_ text: String) {
        send("clip " + (text.addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? text))
    }
    func fetchClipboard() { clipboard = nil; send("getclip") }
    private func later(_ run: @escaping @MainActor () -> Void) {
        Task { try? await Task.sleep(nanoseconds: 700_000_000); run() }
    }
    // Letters with modifiers held, e.g. ⌘ + "w" (flags as CGEventFlags' raw value).
    func chord(_ flags: UInt64, _ text: String) {
        send("km \(flags) " + (text.addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? text))
    }
    func keyCode(_ code: Int, flags: UInt64 = 0) { send("kc \(code) \(flags)") }

    func send(_ command: String) {
        guard let connection, code.count == 6 else { return }
        connection.send(content: Data("\(code) \(command)".utf8), completion: .idempotent)
    }

    func move(_ dx: Double, _ dy: Double) { send(String(format: "m %.1f %.1f", dx, dy)) }
    func scroll(_ dx: Double, _ dy: Double, phase: Int = 0, momentum: Int = 0) {
        send(String(format: "s %.2f %.2f %d %d", dx, dy, phase, momentum))
    }
    func click() { send("c") }
    func rightClick() { send("r") }
    func down() { send("d") }
    func up() { send("u") }
    func key(_ name: String) { send("k \(name)") }
    func type(_ text: String) {
        send("t " + (text.addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? text))
    }
}

// The trackpad settings of the Mac, so the pad here moves and swipes the way your own trackpad does.
struct TrackpadSettings: Equatable {
    var speed = 1.0          // Tracking speed, 0 (slow) to 3 (fast)
    var natural = true       // Natural scrolling: content follows your fingers
    var pagesTwoFingers = true
    var rightClick = true    // Secondary click with two fingers
    var threeFingerDrag = false
    var horizontal3 = 2      // 0 off, 1 swipe between pages, 2 swipe between desktops
    var vertical3 = 2        // 2: Mission Control up, App Exposé down
    var horizontal4 = 2
    var vertical4 = 2
    var appExpose = false    // App Exposé on the swipe down
    var pinch = true         // Zoom in or out
    var lookUp = false       // Look up with a three-finger tap
    var launchpad = true     // Pinch with thumb and three fingers: Launchpad; spread: show desktop

    init() {}

    init<S: Sequence>(_ words: S) where S.Element == String {
        var v: [String: String] = [:]
        for word in words {
            let pair = word.split(separator: "=", maxSplits: 1).map(String.init)
            if pair.count == 2 { v[pair[0]] = pair[1] }
        }
        func on(_ key: String, _ fallback: Bool) -> Bool { v[key].map { $0 != "0" } ?? fallback }
        func int(_ key: String, _ fallback: Int) -> Int { v[key].flatMap { Int($0) } ?? fallback }
        speed = v["speed"].flatMap { Double($0) } ?? 1
        natural = on("natural", true)
        pagesTwoFingers = on("pages2", true)
        rightClick = on("right", true)
        threeFingerDrag = on("drag3", false)
        horizontal3 = int("h3", 2)
        vertical3 = int("v3", 2)
        horizontal4 = int("h4", 2)
        vertical4 = int("v4", 2)
        appExpose = on("expose", false)
        pinch = on("pinch", true)
        lookUp = int("tap3", 0) == 2
        launchpad = int("pinch4", 2) == 2
    }
}
