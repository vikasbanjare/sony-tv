import Foundation
import Network

// Talks to the Mac helper (mac/TVRemoteMac.swift) on the same Wi-Fi: finds it by Bonjour
// ("_tvmac._udp"), then sends one short text message per packet, each starting with the pairing code.
@MainActor
final class MacLink: ObservableObject {
    enum State: Equatable { case looking, connected(String), wrongCode, noCode, needsAccess }

    @Published private(set) var state: State = .noCode
    @Published private(set) var macName = ""
    // Your Mac's trackpad settings, as the helper reads them (System Settings → Trackpad).
    @Published private(set) var settings = TrackpadSettings()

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
            while !Task.isCancelled {
                self?.send("hi")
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

    // MARK: Commands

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
