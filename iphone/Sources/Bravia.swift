import Foundation
import Network

// One button on the remote, with its code in Sony's Simple IP control (setIrccCode).
enum RemoteKey {
    case up, down, left, right, ok, back, home, options, input, volumeUp, volumeDown, mute, play, pause

    var code: Int {
        switch self {
        case .home: return 6
        case .options: return 7
        case .back: return 8
        case .up: return 9
        case .down: return 10
        case .right: return 11
        case .left: return 12
        case .ok: return 13
        case .volumeUp: return 30
        case .volumeDown: return 31
        case .mute: return 32
        case .play: return 78
        case .pause: return 84
        case .input: return 101
        }
    }
}

struct TVApp: Identifiable, Hashable {
    let title: String
    let uri: String
    let icon: URL?
    var id: String { uri }
}

enum TVState: Equatable {
    case needsSetup, connecting, on, standby
    case failed(String)
}

enum BraviaError: LocalizedError {
    case noAnswer, wrongKey, http(Int), api(Int, String)

    var errorDescription: String? {
        switch self {
        case .noAnswer: return "The TV didn't answer."
        case .wrongKey: return "The TV refused the key. Check the pre-shared key."
        case .http(let code): return "The TV answered with error \(code)."
        case .api(let code, let text): return "The TV said: \(text) (\(code))."
        }
    }
}

// Controls a Sony BRAVIA over the home network.
//   Buttons, power, volume: Simple IP control (TCP port 20060, no key). See SimpleIP.
//   Your apps and typing: the TV's web control, only when a pre-shared key is set on the TV and here.
@MainActor
final class Bravia: ObservableObject {
    @Published var host: String {
        didSet {
            UserDefaults.standard.set(host, forKey: "host")
            ssip.use(address)
            apps = []
        }
    }
    @Published var psk: String {
        didSet { Keychain.save(psk); apps = [] }
    }
    @Published private(set) var state: TVState = .needsSetup
    @Published private(set) var apps: [TVApp] = []
    @Published private(set) var playing = true

    private let ssip = SimpleIP()
    private var queue: Task<Void, Never>?
    private let session: URLSession = {
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = 3
        config.timeoutIntervalForResource = 5
        config.waitsForConnectivity = false
        return URLSession(configuration: config)
    }()

    // Shown first, in this order, when the TV has them.
    private static let favourites = ["Netflix", "YouTube", "Prime Video", "JioHotstar", "Disney+ Hotstar", "Hotstar",
                                     "Apple TV", "SonyLIV", "Spotify"]

    init() {
        host = UserDefaults.standard.string(forKey: "host") ?? "192.168.1.50"
        psk = Keychain.load()
        ssip.use(address)
        ssip.onNotify = { [weak self] command, value in
            guard let self, command == "POWR" else { return }
            self.state = value.hasSuffix("1") ? .on : .standby
        }
    }

    private var address: String { host.trimmingCharacters(in: .whitespaces) }
    var isSetUp: Bool { !address.isEmpty }
    var canType: Bool { !psk.isEmpty }

    // Checks the TV answers and whether it's on; with a key, also fetches your apps.
    func connect() async {
        guard isSetUp else { state = .needsSetup; return }
        if state != .on && state != .standby { state = .connecting }
        do {
            let power = try await ssip.enquire("POWR")
            state = power.hasSuffix("1") ? .on : .standby
        } catch {
            state = .failed(message(error))
            return
        }
        if canType && apps.isEmpty {
            Task { await self.loadApps() }
        }
    }

    // When the app goes to the background: drop the connection; it reconnects on the next press.
    func disconnect() {
        ssip.close(BraviaError.noAnswer)
    }

    func press(_ key: RemoteKey) {
        let parameter = Self.padded(key.code)
        enqueue { try await self.ssip.control("IRCC", parameter) }
    }

    // Sony's remote has separate Play and Pause buttons, so this alternates between them.
    func playPause() {
        press(playing ? .pause : .play)
        playing.toggle()
    }

    // Off goes to standby. On works from standby when the TV keeps its network on (Remote start).
    func power() {
        let turnOn = state != .on
        enqueue {
            try await self.ssip.control("POWR", turnOn ? "0000000000000001" : "0000000000000000")
            self.state = turnOn ? .on : .standby
        }
    }

    func open(_ app: TVApp) {
        enqueue { _ = try await self.call("appControl", "setActiveApp", params: [["uri": app.uri]]) }
    }

    // Types into the text box that has focus on the TV (needs the key).
    func type(_ text: String) {
        enqueue { _ = try await self.call("appControl", "setTextForm", params: [text]) }
    }

    private static func padded(_ number: Int) -> String {
        let digits = String(number)
        return String(repeating: "0", count: max(0, 16 - digits.count)) + digits
    }

    // One request at a time, in order, so quick presses reach the TV in the order they were made.
    private func enqueue(_ work: @escaping @MainActor () async throws -> Void) {
        let previous = queue
        queue = Task { @MainActor in
            await previous?.value
            do {
                try await work()
                if case .failed = self.state { self.state = .on }
            } catch {
                self.state = .failed(self.message(error))
            }
        }
    }

    private func message(_ error: Error) -> String {
        if let error = error as? BraviaError { return error.errorDescription ?? "Something went wrong." }
        if let error = error as? NWError, case .posix(let code) = error, code == .ECONNREFUSED {
            return "The TV turned the app away. On the TV, turn on Simple IP control "
                + "(Settings → Network & Internet → Home network → IP control)."
        }
        if error is NWError || error is URLError {
            return "Can't reach the TV at \(address). Is the TV on, is this iPhone on the same Wi-Fi, and is Local "
                + "Network on for TV Remote (Settings → Privacy & Security → Local Network)?"
        }
        return error.localizedDescription
    }

    // MARK: - The TV's web control (with the pre-shared key)

    private func call(_ service: String, _ method: String, params: [Any] = [], version: String = "1.0") async throws -> Any? {
        guard let url = URL(string: "http://\(address)/sony/\(service)") else { throw BraviaError.noAnswer }
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue(psk, forHTTPHeaderField: "X-Auth-PSK")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        let payload: [String: Any] = ["method": method, "id": 1, "params": params, "version": version]
        request.httpBody = try JSONSerialization.data(withJSONObject: payload)
        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse else { throw BraviaError.noAnswer }
        if http.statusCode == 403 || http.statusCode == 401 { throw BraviaError.wrongKey }
        guard (200..<300).contains(http.statusCode) else { throw BraviaError.http(http.statusCode) }
        let json = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
        if let error = json?["error"] as? [Any] {
            let code = error.first as? Int ?? 0
            if code == 403 || code == 401 { throw BraviaError.wrongKey }
            throw BraviaError.api(code, error.count > 1 ? "\(error[1])" : "error")
        }
        return json?["result"]
    }

    private func loadApps() async {
        guard let result = (try? await call("appControl", "getApplicationList")) as? [Any],
              let list = result.first as? [[String: Any]] else { return }
        let all: [TVApp] = list.compactMap { item in
            guard let title = item["title"] as? String, let uri = item["uri"] as? String else { return nil }
            let icon = (item["icon"] as? String).flatMap { $0.isEmpty ? nil : URL(string: $0) }
            return TVApp(title: title, uri: uri, icon: icon)
        }
        var picked: [TVApp] = []
        for name in Self.favourites {
            if let app = all.first(where: { $0.title.caseInsensitiveCompare(name) == .orderedSame }),
               !picked.contains(app) {
                picked.append(app)
            }
        }
        apps = picked.isEmpty ? Array(all.prefix(8)) : picked
    }
}
