import Foundation
import Network

// Talks to the small helper in our TV home screen (RemoteService.java, port 8642), which opens apps:
// Sony's Simple IP control only sends remote buttons. One line out, the answer back:
//   "apps"            → "package<TAB>name" lines, then "."
//   "open <package>"  → "ok" or "no"
//   "icon <package>"  → the app's own TV banner (its logo) as base64 PNG, or "-"
//   "appicon <package>" → the app's square icon as base64 PNG, or "-"
//   "flash"           → "ok", then the TV flashes black, white, red, green and blue (Sync with TV)
@MainActor
final class TVHelper {
    static let port: NWEndpoint.Port = 8642
    var host = ""

    func installedApps() async throws -> [String: String] {
        let text = try await request("apps", until: "\n.\n", wait: 15)
        var apps: [String: String] = [:]
        for line in text.split(separator: "\n") where line != "." {
            let parts = line.split(separator: "\t", maxSplits: 1).map(String.init)
            if parts.count == 2 { apps[parts[0]] = parts[1] }
        }
        return apps
    }

    func open(_ package: String) async throws -> Bool {
        let answer = try await request("open \(package)", until: "\n")
        return answer.hasPrefix("ok")
    }

    // Sleep timer kept on the TV: off after that many minutes (0 cancels). False from an older home screen.
    func sleep(in minutes: Int) async throws -> Bool {
        try await request("sleep \(minutes)", until: "\n").hasPrefix("ok")
    }

    // Minutes left on the TV's sleep timer (0: none).
    func sleepLeft() async throws -> Int {
        Int(try await request("sleep?", until: "\n").trimmingCharacters(in: .whitespacesAndNewlines)) ?? 0
    }

    // Asks the TV to flash its calibration colours (about 2.3 s, starting now) for Sync with TV.
    func flash() async throws -> Bool {
        try await request("flash", until: "\n").hasPrefix("ok")
    }

    // The app's square icon (newer home screens), for an iPhone-style rounded icon.
    func appIcon(_ package: String) async throws -> Data? {
        let answer = try await request("appicon \(package)", until: "\n", wait: 8).trimmingCharacters(in: .whitespacesAndNewlines)
        guard answer != "-", answer != "?", !answer.isEmpty else { return nil }
        return Data(base64Encoded: answer)
    }

    func icon(_ package: String) async throws -> Data? {
        let answer = try await request("icon \(package)", until: "\n", wait: 8).trimmingCharacters(in: .whitespacesAndNewlines)
        guard answer != "-", !answer.isEmpty else { return nil }
        return Data(base64Encoded: answer)
    }

    // A short connection per request: send one line, read until the end marker, close.
    private func request(_ line: String, until end: String, wait: Double = 4) async throws -> String {
        guard !host.isEmpty else { throw BraviaError.noAnswer }
        let tcp = NWProtocolTCP.Options()
        tcp.connectionTimeout = 3
        let connection = NWConnection(host: NWEndpoint.Host(host), port: Self.port, using: NWParameters(tls: nil, tcp: tcp))
        let exchange = Exchange(connection: connection, line: line, end: end, wait: wait)
        return try await exchange.run()
    }
}

// One request on one connection, finished exactly once (answer, error or timeout: 4 s, longer for the app list and icons).
@MainActor
private final class Exchange {
    private let connection: NWConnection
    private let line: String
    private let end: String
    private var received = Data()
    private let wait: Double
    private var continuation: CheckedContinuation<String, Error>?

    init(connection: NWConnection, line: String, end: String, wait: Double) {
        self.connection = connection
        self.line = line
        self.end = end
        self.wait = wait
    }

    func run() async throws -> String {
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<String, Error>) in
            self.continuation = continuation
            connection.stateUpdateHandler = { [weak self] state in
                MainActor.assumeIsolated { self?.changed(state) }
            }
            connection.start(queue: .main)
            Task { @MainActor in
                try? await Task.sleep(nanoseconds: UInt64(self.wait * 1_000_000_000))
                self.finish(.failure(BraviaError.noAnswer))
            }
        }
    }

    private func changed(_ state: NWConnection.State) {
        switch state {
        case .ready:
            connection.send(content: Data((line + "\n").utf8), completion: .contentProcessed { _ in })
            read()
        case .failed(let error), .waiting(let error):
            finish(.failure(error))
        default:
            break
        }
    }

    private func read() {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 65536) { [weak self] data, _, isComplete, error in
            MainActor.assumeIsolated {
                guard let self else { return }
                if let data { self.received.append(data) }
                let text = String(decoding: self.received, as: UTF8.self)
                if text.hasSuffix(self.end) || (self.end == "\n.\n" && text == ".\n") {
                    self.finish(.success(text))
                } else if let error {
                    self.finish(.failure(error))
                } else if isComplete {
                    self.finish(text.isEmpty ? .failure(BraviaError.noAnswer) : .success(text))
                } else {
                    self.read()
                }
            }
        }
    }

    private func finish(_ result: Result<String, Error>) {
        guard let continuation else { return }
        self.continuation = nil
        connection.cancel()
        continuation.resume(with: result)
    }
}
