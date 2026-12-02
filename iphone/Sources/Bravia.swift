import Foundation

// One button on the remote: the name the TV gives it, and Sony's usual code in case the TV doesn't
// list it. The TV's own list (getRemoteControllerInfo) wins when it has one.
enum RemoteKey: CaseIterable {
    case up, down, left, right, ok, back, home, volumeUp, volumeDown, mute, play, pause, powerOff

    var tvName: String {
        switch self {
        case .up: return "Up"
        case .down: return "Down"
        case .left: return "Left"
        case .right: return "Right"
        case .ok: return "Confirm"
        case .back: return "Return"
        case .home: return "Home"
        case .volumeUp: return "VolumeUp"
        case .volumeDown: return "VolumeDown"
        case .mute: return "Mute"
        case .play: return "Play"
        case .pause: return "Pause"
        case .powerOff: return "PowerOff"
        }
    }

    var fallbackCode: String {
        switch self {
        case .up: return "AAAAAQAAAAEAAAB0Aw=="
        case .down: return "AAAAAQAAAAEAAAB1Aw=="
        case .left: return "AAAAAQAAAAEAAAA0Aw=="
        case .right: return "AAAAAQAAAAEAAAAzAw=="
        case .ok: return "AAAAAQAAAAEAAABlAw=="
        case .back: return "AAAAAgAAAJcAAAAjAw=="
        case .home: return "AAAAAQAAAAEAAABgAw=="
        case .volumeUp: return "AAAAAQAAAAEAAAASAw=="
        case .volumeDown: return "AAAAAQAAAAEAAAATAw=="
        case .mute: return "AAAAAQAAAAEAAAAUAw=="
        case .play: return "AAAAAgAAAJcAAAAaAw=="
        case .pause: return "AAAAAgAAAJcAAAAZAw=="
        case .powerOff: return "AAAAAQAAAAEAAAAvAw=="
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

// Talks to a Sony BRAVIA over the home network, with its own "IP control":
//   buttons   POST http://<tv>/sony/IRCC          (the same codes as the infrared remote)
//   the rest  POST http://<tv>/sony/<service>     (JSON: power, the app list, opening an app, typing)
// Every request carries the pre-shared key set on the TV, in the X-Auth-PSK header.
@MainActor
final class Bravia: ObservableObject {
    @Published var host: String {
        didSet { UserDefaults.standard.set(host, forKey: "host"); forget() }
    }
    @Published var psk: String {
        didSet { Keychain.save(psk); forget() }
    }
    @Published private(set) var state: TVState = .needsSetup
    @Published private(set) var apps: [TVApp] = []
    @Published private(set) var playing = true

    private var codes: [String: String] = [:]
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
    }

    var isSetUp: Bool {
        !host.trimmingCharacters(in: .whitespaces).isEmpty && !psk.isEmpty
    }

    private func forget() {
        codes = [:]
        apps = []
    }

    // Checks the TV answers, whether it's on, and fetches its button codes and apps once.
    func connect() async {
        guard isSetUp else { state = .needsSetup; return }
        if state != .on && state != .standby { state = .connecting }
        do {
            let result = try await call("system", "getPowerStatus")
            let status = ((result as? [Any])?.first as? [String: Any])?["status"] as? String
            state = status == "active" ? .on : .standby
        } catch {
            state = .failed(message(error))
            return
        }
        // The button codes and the app list come in the background, so Connect finishes as soon as
        // the TV has answered.
        if codes.isEmpty || apps.isEmpty {
            Task {
                if self.codes.isEmpty { await self.loadCodes() }
                if self.apps.isEmpty { await self.loadApps() }
            }
        }
    }

    func press(_ key: RemoteKey) {
        let code = codes[key.tvName] ?? key.fallbackCode
        enqueue { try await self.ircc(code) }
    }

    // Sony's remote has separate Play and Pause buttons, so this alternates between them.
    func playPause() {
        press(playing ? .pause : .play)
        playing.toggle()
    }

    func open(_ app: TVApp) {
        enqueue { _ = try await self.call("appControl", "setActiveApp", params: [["uri": app.uri]]) }
    }

    // Types into the text box that has focus on the TV.
    func type(_ text: String) {
        enqueue { _ = try await self.call("appControl", "setTextForm", params: [text]) }
    }

    // Off goes to standby. On works from standby when "Remote start" is turned on in the TV's settings.
    func power() {
        let turnOn = state != .on
        enqueue {
            _ = try await self.call("system", "setPowerStatus", params: [["status": turnOn]])
            self.state = turnOn ? .on : .standby
            if turnOn, self.apps.isEmpty { await self.loadApps() }
        }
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

    // MARK: - Requests

    private func ircc(_ code: String) async throws {
        let body = "<?xml version=\"1.0\"?><s:Envelope xmlns:s=\"http://schemas.xmlsoap.org/soap/envelope/\" "
            + "s:encodingStyle=\"http://schemas.xmlsoap.org/soap/encoding/\"><s:Body>"
            + "<u:X_SendIRCC xmlns:u=\"urn:schemas-sony-com:service:IRCC:1\"><IRCCCode>\(code)</IRCCCode></u:X_SendIRCC>"
            + "</s:Body></s:Envelope>"
        var request = try makeRequest("IRCC")
        request.setValue("text/xml; charset=UTF-8", forHTTPHeaderField: "Content-Type")
        request.setValue("\"urn:schemas-sony-com:service:IRCC:1#X_SendIRCC\"", forHTTPHeaderField: "SOAPACTION")
        request.httpBody = Data(body.utf8)
        let (_, response) = try await session.data(for: request)
        try check(response)
    }

    private func call(_ service: String, _ method: String, params: [Any] = [], version: String = "1.0") async throws -> Any? {
        var request = try makeRequest(service)
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        let payload: [String: Any] = ["method": method, "id": 1, "params": params, "version": version]
        request.httpBody = try JSONSerialization.data(withJSONObject: payload)
        let (data, response) = try await session.data(for: request)
        try check(response)
        let json = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
        if let error = json?["error"] as? [Any] {
            let code = error.first as? Int ?? 0
            if code == 403 || code == 401 { throw BraviaError.wrongKey }
            throw BraviaError.api(code, error.count > 1 ? "\(error[1])" : "error")
        }
        return json?["result"]
    }

    private func makeRequest(_ service: String) throws -> URLRequest {
        let address = host.trimmingCharacters(in: .whitespaces)
        guard let url = URL(string: "http://\(address)/sony/\(service)") else { throw BraviaError.noAnswer }
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue(psk, forHTTPHeaderField: "X-Auth-PSK")
        return request
    }

    private func check(_ response: URLResponse) throws {
        guard let http = response as? HTTPURLResponse else { throw BraviaError.noAnswer }
        if http.statusCode == 403 || http.statusCode == 401 { throw BraviaError.wrongKey }
        guard (200..<300).contains(http.statusCode) else { throw BraviaError.http(http.statusCode) }
    }

    private func message(_ error: Error) -> String {
        if let error = error as? BraviaError { return error.errorDescription ?? "Something went wrong." }
        if let error = error as? URLError {
            switch error.code {
            case .notConnectedToInternet:
                return "TV Remote isn't allowed on your Wi-Fi. On the iPhone: Settings → TV Remote → Local Network → On."
            case .timedOut, .cannotConnectToHost, .cannotFindHost, .networkConnectionLost:
                return "Can't reach the TV at \(host). Is this iPhone on the same Wi-Fi as the TV, and is IP control on?"
            default:
                break
            }
        }
        return error.localizedDescription
    }

    private func loadCodes() async {
        guard let result = (try? await call("system", "getRemoteControllerInfo")) as? [Any],
              result.count > 1, let list = result[1] as? [[String: Any]] else { return }
        for item in list {
            if let name = item["name"] as? String, let value = item["value"] as? String { codes[name] = value }
        }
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
