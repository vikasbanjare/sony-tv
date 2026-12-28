import Foundation
import Network

// An app tile on the remote: its name, its Android package, and its brand colours (background, text).
struct TVApp: Identifiable, Hashable {
    let title: String
    var package: String
    let background: UInt32
    let foreground: UInt32
    var others: [String] = []   // other packages the same app ships as on some TVs
    var named: String? = nil    // or: an app on the TV whose name contains this
    var id: String { package }

    // The main apps, in the order they're shown when the TV has them.
    static let known: [TVApp] = [
        TVApp(title: "Netflix", package: "com.netflix.ninja", background: 0x000000, foreground: 0xE50914),
        TVApp(title: "YouTube", package: "com.google.android.youtube.tv", background: 0xFF0033, foreground: 0xFFFFFF,
              others: ["com.google.android.youtube.googletv"], named: "youtube"),
        TVApp(title: "Prime Video", package: "com.amazon.amazonvideo.livingroom", background: 0x00A8E1, foreground: 0xFFFFFF,
              others: ["com.amazon.avod.thirdpartyclient"], named: "prime video"),
        TVApp(title: "JioHotstar", package: "in.startv.hotstartvonly", background: 0x0B1957, foreground: 0xFFFFFF,
              others: ["in.startv.hotstar", "in.startv.hotstar.dplus.tv"], named: "hotstar"),
        TVApp(title: "Apple TV", package: "com.apple.atve.androidtv.appletv", background: 0x1C1C1E, foreground: 0xFFFFFF),
        TVApp(title: "SonyLIV", package: "com.sonyliv", background: 0x111111, foreground: 0xF5F5F5),
        TVApp(title: "Spotify", package: "com.spotify.tv.android", background: 0x1DB954, foreground: 0x000000),
        TVApp(title: "YT Music", package: "com.google.android.youtube.tvmusic", background: 0x212121, foreground: 0xFF0033),
    ]
    static let defaults = Array(known.prefix(4))
}

enum TVState: Equatable {
    case needsSetup, connecting, on, standby
    case failed(String)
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
            helper.host = address
        }
    }
    @Published var psk: String {
        didSet { Keychain.save(psk) }
    }
    @Published private(set) var state: TVState = .needsSetup
    @Published private(set) var apps: [TVApp] = Bravia.savedApps() ?? TVApp.defaults
    // Each app's real icon (square, from the TV; its banner on older home screens), fetched once and kept.
    @Published private(set) var logos: [String: Data] = [:]
    @Published private(set) var playing = true
    // The TV's volume (0-100) and mute, as the TV reports them; nil until it has answered.
    @Published private(set) var volume: Int?
    @Published private(set) var muted = false
    // Looking for the TV on this Wi-Fi; and, when it doesn't answer, the one thing to do about it.
    @Published private(set) var searching = false
    @Published private(set) var fix: TVFix?
    // HDMI inputs (named by the TV when it has the key) and which one is showing; picture modes (needs the key).
    @Published private(set) var inputs: [TVInput] = (1...4).map { TVInput(port: $0) }
    @Published private(set) var input: Int?
    @Published private(set) var pictureModes: [String] = []
    @Published private(set) var pictureMode: String?

    private let ssip = SimpleIP()
    private let helper = TVHelper()
    private var queue: Task<Void, Never>?
    private let session: URLSession = {
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = 3
        config.timeoutIntervalForResource = 5
        config.waitsForConnectivity = false
        return URLSession(configuration: config)
    }()

    init() {
        host = UserDefaults.standard.string(forKey: "host") ?? "192.168.1.50"
        psk = Keychain.load()
        logos = Self.cachedLogos()
        ssip.use(address)
        helper.host = address
        ssip.onNotify = { [weak self] command, value in
            guard let self else { return }
            switch command {
            case "POWR": self.state = value.hasSuffix("1") ? .on : .standby
            case "VOLU": if let level = Int(value) { self.volume = level }
            case "AMUT": self.muted = value.hasSuffix("1")
            case "INPT": self.input = Self.hdmiPort(value)
            default: break
            }
        }
    }

    private var address: String { host.trimmingCharacters(in: .whitespaces) }
    var isSetUp: Bool { !address.isEmpty }
    var canType: Bool { !psk.isEmpty }

    // Checks the TV answers and whether it's on, then which of the main apps it has. If it doesn't answer, looks
    // for it: first the TV saved for this Wi-Fi, then every address on it (a friend's place, or a new address).
    func connect(searchIfLost: Bool = true) async {
        if !isSetUp, searchIfLost { await locate(); if isSetUp { return } }
        guard isSetUp else { state = .needsSetup; fix = .search; return }
        if state != .on && state != .standby { state = .connecting }
        do {
            let power = try await ssip.enquire("POWR")
            state = power.hasSuffix("1") ? .on : .standby
            fix = nil
        } catch {
            if let error = error as? NWError, case .posix(let code) = error, code == .ECONNREFUSED {
                state = .failed(message(error)); fix = .setup; return
            }
            if searchIfLost, await locate() { return }
            state = .failed(message(error))
            fix = savedMAC != nil && TVFinder.network() == savedNetwork ? .wake : .search
            return
        }
        remember()
        if let level = try? await ssip.enquire("VOLU"), let number = Int(level) { volume = number }
        if let mute = try? await ssip.enquire("AMUT") { muted = mute.hasSuffix("1") }
        if let current = try? await ssip.enquire("INPT") { input = Self.hdmiPort(current) }
        if savedMAC == nil || savedNetwork != TVFinder.network() { await learnMAC() }
        Task { await self.loadApps() }
        Task { await self.loadInputsAndPicture() }
        Task { await self.refreshSleep() }
    }

    // Looks for the TV: the one saved for this Wi-Fi, else any Sony TV on it. True when one answered.
    @discardableResult
    func locate() async -> Bool {
        guard !searching else { return false }
        searching = true
        defer { searching = false }
        var candidates: [String] = []
        if let network = TVFinder.network(), let saved = Self.tvByNetwork[network], saved != address { candidates.append(saved) }
        for ip in candidates where await TVFinder.find(among: [ip]).isEmpty == false {
            host = ip
            await connect(searchIfLost: false)
            return state == .on || state == .standby
        }
        let found = await TVFinder.find()
        guard let ip = found.first(where: { $0 == address }) ?? found.first else { return false }
        host = ip
        await connect(searchIfLost: false)
        return state == .on || state == .standby
    }

    // Wakes a TV in deep standby (its control is off then): Wake-on-LAN, then waits for it and turns it on.
    func wake() {
        guard let mac = savedMAC else { Task { await connect() }; return }
        state = .connecting
        fix = nil
        Task {
            for attempt in 0..<12 {
                if attempt % 3 == 0 { TVFinder.wake(mac: mac, ip: address) }
                try? await Task.sleep(nanoseconds: 1_500_000_000)
                ssip.close(BraviaError.noAnswer)
                if (try? await ssip.enquire("POWR")) != nil {
                    try? await ssip.control("POWR", "0000000000000001")
                    await connect(searchIfLost: false)
                    return
                }
            }
            state = .failed("The TV didn't wake up. On the TV, turn on Remote start (Settings → Network & Internet → "
                            + "Remote start) so it can be woken over Wi-Fi.")
            fix = .search
        }
    }

    // Turns the TV on whatever state it's in (standby, or deep standby by waking it), and waits for it.
    func turnOn() async {
        await connect()
        if state == .standby {
            try? await ssip.control("POWR", "0000000000000001")
            state = .on
            try? await Task.sleep(nanoseconds: 2_500_000_000)
        } else if case .failed = state, fix == .wake {
            wake()
            for _ in 0..<50 where state == .connecting { try? await Task.sleep(nanoseconds: 500_000_000) }
            if state == .on { try? await Task.sleep(nanoseconds: 2_500_000_000) }
        }
    }

    func setInput(_ port: Int) {
        input = port
        enqueue { try await self.ssip.control("INPT", String(format: "%08d%08d", 1, port)) }
    }

    func setPictureMode(_ mode: String) {
        pictureMode = mode
        enqueue {
            _ = try await self.call("video", "setPictureQualitySettings",
                                    params: [["settings": [["target": "pictureMode", "value": mode]]]])
        }
    }

    // MARK: Which TV, on which Wi-Fi

    private static var tvByNetwork: [String: String] {
        get { UserDefaults.standard.dictionary(forKey: "tvByNetwork") as? [String: String] ?? [:] }
        set { UserDefaults.standard.set(newValue, forKey: "tvByNetwork") }
    }
    private var savedMAC: String? { UserDefaults.standard.string(forKey: "tvMAC.\(address)") }
    private var savedNetwork: String? { UserDefaults.standard.string(forKey: "tvNetwork.\(address)") }

    private func remember() {
        guard let network = TVFinder.network() else { return }
        Self.tvByNetwork[network] = address
        UserDefaults.standard.set(network, forKey: "tvNetwork.\(address)")
    }

    // The TV's MAC address, for waking it later. Simple IP answers it for wired (eth0) or Wi-Fi (wlan0).
    private func learnMAC() async {
        for interface in ["wlan0", "eth0"] {
            let parameter = interface + String(repeating: "#", count: 16 - interface.count)
            guard let answer = try? await ssip.enquire("MADR", parameter) else { continue }
            let hex = answer.lowercased().filter(\.isHexDigit)
            if hex.count >= 12, hex.prefix(12) != "000000000000" {
                UserDefaults.standard.set(String(hex.prefix(12)), forKey: "tvMAC.\(address)")
                return
            }
        }
    }

    // "0000000100000002" → HDMI 2; anything that isn't HDMI → nil.
    private static func hdmiPort(_ value: String) -> Int? {
        guard value.count == 16, Int(value.prefix(8)) == 1 else { return nil }
        return Int(value.suffix(8))
    }

    // With the key: the names the TV gives its inputs, and its picture modes.
    private func loadInputsAndPicture() async {
        guard canType else { return }
        if let result = try? await call("avContent", "getCurrentExternalInputsStatus", version: "1.1") as? [Any],
           let rows = result.first as? [[String: Any]] {
            var list: [TVInput] = []
            for row in rows {
                guard let uri = row["uri"] as? String, uri.contains("hdmi"),
                      let port = uri.split(separator: "=").last.flatMap({ Int($0) }) else { continue }
                let label = (row["label"] as? String).flatMap { $0.isEmpty ? nil : $0 }
                list.append(TVInput(port: port, label: label, connected: row["connection"] as? Bool ?? true))
            }
            if !list.isEmpty { inputs = list.sorted { $0.port < $1.port } }
        }
        if let result = try? await call("video", "getPictureQualitySettings", params: [["target": "pictureMode"]]) as? [Any],
           let rows = result.first as? [[String: Any]], let row = rows.first {
            pictureMode = row["currentValue"] as? String
            pictureModes = (row["candidate"] as? [[String: Any]] ?? []).compactMap { $0["value"] as? String }
            UserDefaults.standard.set(pictureModes, forKey: "pictureModes")
        }
    }

    // When the app goes to the background: drop the connection; it reconnects on the next press.
    func disconnect() {
        ssip.close(BraviaError.noAnswer)
    }

    func press(_ key: RemoteKey) {
        // Show the change straight away; the TV's own report corrects it a moment later.
        switch key {
        case .volumeUp: volume = volume.map { min(100, $0 + 1) }; muted = false
        case .volumeDown: volume = volume.map { max(0, $0 - 1) }
        case .mute: muted.toggle()
        default: break
        }
        let parameter = key.parameter
        enqueue { try await self.ssip.control("IRCC", parameter) }
    }

    // Turns the volume up (positive) or down (negative) by that many steps, from a swipe on the card.
    func stepVolume(_ steps: Int) {
        guard steps != 0 else { return }
        for _ in 0..<abs(steps) { press(steps > 0 ? .volumeUp : .volumeDown) }
    }

    // Sets the volume straight to a level (0-100), from the volume slider. While dragging, only the latest
    // level is sent, about 12 times a second, so the TV keeps up however fast you slide.
    func setVolume(_ level: Int) {
        let level = max(0, min(100, level))
        volume = level
        pendingVolume = level
        guard volumeSender == nil else { return }
        volumeSender = Task { @MainActor in
            while let next = self.pendingVolume {
                self.pendingVolume = nil
                try? await self.ssip.control("VOLU", String(format: "%016d", next))
                try? await Task.sleep(nanoseconds: 80_000_000)
            }
            self.volumeSender = nil
        }
    }
    private var pendingVolume: Int?
    private var volumeSender: Task<Void, Never>?

    // Sony's remote has separate Play and Pause buttons, so this alternates between them.
    func playPause() {
        // Shared with the Lock Screen and Siri actions, so they all alternate together.
        playing = UserDefaults.standard.object(forKey: "playing") as? Bool ?? playing
        press(playing ? .pause : .play)
        playing.toggle()
        UserDefaults.standard.set(playing, forKey: "playing")
    }

    // Off goes to standby. On works from standby when the TV keeps its network on (Remote start); from deep
    // standby (it doesn't answer at all) it's woken over Wi-Fi first.
    func power() {
        if case .failed = state, fix == .wake { wake(); return }
        let turnOn = state != .on
        enqueue {
            try await self.ssip.control("POWR", turnOn ? "0000000000000001" : "0000000000000000")
            self.state = turnOn ? .on : .standby
        }
    }

    // Opens an app through our home screen's helper on the TV. A problem shows as a short notice; the
    // remote buttons keep working either way.
    func open(_ app: TVApp) {
        Task {
            do {
                if try await helper.open(app.package) == false {
                    show("\(app.title) isn't installed on the TV.")
                }
            } catch {
                show("The TV's home screen didn't answer, so apps can't open yet. Update it from the Mac: "
                     + "cd ~/sony-tv && git pull && sh build.sh && sh install.sh " + address)
            }
        }
    }

    // Minutes left on the TV's sleep timer (0: off); the timer itself runs on the TV.
    @Published private(set) var sleepMinutes = 0

    func setSleep(_ minutes: Int) {
        Task {
            do {
                if try await helper.sleep(in: minutes) {
                    sleepMinutes = minutes
                    show(minutes == 0 ? "Sleep timer off." : "The TV will turn off in \(minutes) minutes.")
                } else {
                    show("The TV didn't take the sleep timer.")
                }
            } catch {
                show("The sleep timer needs the latest TV home screen. Update it from the Mac: "
                     + "cd ~/sony-tv && git pull && sh build.sh && sh install.sh " + address)
            }
        }
    }

    func refreshSleep() async {
        if let left = try? await helper.sleepLeft() { sleepMinutes = left }
    }

    @Published private(set) var notice: String?
    private var noticeTask: Task<Void, Never>?

    private func show(_ text: String) {
        notice = text
        noticeTask?.cancel()
        noticeTask = Task {
            try? await Task.sleep(nanoseconds: 7_000_000_000)
            if !Task.isCancelled { self.notice = nil }
        }
    }

    // Types into the text box that has focus on the TV (needs the key).
    func type(_ text: String) {
        enqueue { _ = try await self.call("appControl", "setTextForm", params: [text]) }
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
                if self.fix == nil { self.fix = .search }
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
            return LocalNet.wifiAddress() == nil ? "This iPhone isn't on Wi-Fi." : "The TV isn't answering on this Wi-Fi."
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

    // Shows the main apps the TV actually has, in our order, with the package each one has on this TV,
    // then fetches any logo the iPhone doesn't have yet. Runs on every connect, so a logo that failed
    // once comes the next time. If the helper isn't there (an older home screen), the defaults stay.
    private func loadApps() async {
        // Asked twice before giving up: a TV that has just woken can take a while to list its apps.
        var list = try? await helper.installedApps()
        if list == nil {
            try? await Task.sleep(nanoseconds: 2_000_000_000)
            list = try? await helper.installedApps()
        }
        guard let installed = list, !installed.isEmpty else {
            if !appsWarned {
                appsWarned = true
                show("Couldn't get the list of apps from the TV, so only the main ones show. Update the TV's home screen "
                     + "from the Mac: cd ~/sony-tv && git pull && sh build.sh && sh install.sh " + address)
            }
            return
        }
        var found: [TVApp] = []
        for var app in TVApp.known {
            let byName = app.named.flatMap { word in
                installed.first { $0.value.lowercased().contains(word) && !$0.value.lowercased().contains("music")
                    && !$0.value.lowercased().contains("kids") }?.key
            }
            guard let package = ([app.package] + app.others).first(where: { installed[$0] != nil }) ?? byName else { continue }
            app.package = package
            found.append(app)
        }
        // Then every other app on the TV, by name, leaving out settings, launchers and other system screens.
        let taken = Set(found.map(\.package))
        let skip = ["settings", "launcher", "setup", "tvhome", "com.android.", "com.google.android.tv.", "com.sony.dtv.tvx",
                    "com.google.android.katniss", "com.google.android.backdrop"]
        let rest = installed
            .filter { package, name in
                !taken.contains(package) && !skip.contains { package.lowercased().contains($0) || name.lowercased().contains($0) }
            }
            .sorted { $0.value.localizedCaseInsensitiveCompare($1.value) == .orderedAscending }
            .map { TVApp(title: $0.value, package: $0.key, background: 0xFFFEFB, foreground: 0x2A2A2C) }
        found += rest
        if !found.isEmpty {
            apps = found
            Self.saveApps(found)
        }
        for app in apps where logos[app.package] == nil {
            let square = (try? await helper.appIcon(app.package)) ?? nil
            let banner = square == nil ? ((try? await helper.icon(app.package)) ?? nil) : nil
            if let data = square ?? banner {
                logos[app.package] = data
                Self.cacheLogo(data, for: app.package)
            }
        }
    }

    private var appsWarned = false

    // The last app list from the TV, so the whole row shows straight away next time.
    nonisolated private static func saveApps(_ list: [TVApp]) {
        let rows = list.map { [$0.title, $0.package, String($0.background), String($0.foreground)] }
        UserDefaults.standard.set(rows, forKey: "tvApps")
    }

    nonisolated static func savedApps() -> [TVApp]? {
        guard let rows = UserDefaults.standard.array(forKey: "tvApps") as? [[String]], !rows.isEmpty else { return nil }
        let list = rows.compactMap { r -> TVApp? in
            guard r.count == 4, let bg = UInt32(r[2]), let fg = UInt32(r[3]) else { return nil }
            return TVApp(title: r[0], package: r[1], background: bg, foreground: fg)
        }
        return list.isEmpty ? nil : list
    }

    private static var logoFolder: URL {
        FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0].appendingPathComponent("app-icons", isDirectory: true)
    }

    private static func cachedLogos() -> [String: Data] {
        var out: [String: Data] = [:]
        let files = (try? FileManager.default.contentsOfDirectory(at: logoFolder, includingPropertiesForKeys: nil)) ?? []
        for file in files where file.pathExtension == "png" {
            if let data = try? Data(contentsOf: file) { out[file.deletingPathExtension().lastPathComponent] = data }
        }
        return out
    }

    private static func cacheLogo(_ data: Data, for package: String) {
        try? FileManager.default.createDirectory(at: logoFolder, withIntermediateDirectories: true)
        try? data.write(to: logoFolder.appendingPathComponent(package + ".png"))
    }
}
