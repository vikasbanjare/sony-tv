import Foundation
import Network

// Talks to the Mac helper (mac/TVRemoteMac.swift) on the same Wi-Fi: finds it by Bonjour
// ("_tvmac._udp"), then sends one short text message per packet, each starting with the pairing code.
@MainActor
final class MacLink: ObservableObject {
    enum State: Equatable { case looking, connected(String), wrongCode, noCode, needsAccess }

    @Published private(set) var state: State = .noCode
    @Published private(set) var macName = ""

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
                    switch text {
                    case "ok": self.state = .connected(self.macName.isEmpty ? "your Mac" : self.macName)
                    case "noaccess": self.state = .needsAccess
                    default: self.state = .wrongCode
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
    func scroll(_ dx: Double, _ dy: Double) { send(String(format: "s %.1f %.1f", dx, dy)) }
    func click() { send("c") }
    func rightClick() { send("r") }
    func down() { send("d") }
    func up() { send("u") }
    func key(_ name: String) { send("k \(name)") }
    func type(_ text: String) {
        send("t " + (text.addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? text))
    }
}
