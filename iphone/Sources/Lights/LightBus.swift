import Darwin
import Foundation
import Network

// Smart lights on the home Wi-Fi, found and driven directly (no cloud, no brand apps):
//   Philips WiZ:  JSON over UDP port 38899 ("getPilot" to find, "setPilot" to set). Fast enough for
//                 live colour. In the WiZ app, Settings → Security → "Allow local communication" on.
//   Yeelight / Mi (Yeelight-made) lamps: JSON lines over TCP port 55443, after "LAN Control" is
//                 turned on in the Yeelight app. Live colour uses the lamp's "music mode": it connects
//                 back to the iPhone and then takes commands without its once-a-second limit.
//   Mi Home lights without LAN Control: Xiaomi's own encrypted local control, UDP port 54321, with
//                 each light's key from your Xiaomi account. See MiioLink.
// Which part of the TV picture a light follows while syncing.
enum Follow: String, Codable, CaseIterable, Identifiable {
    case main1, main2, main3, whole, top, bottom, left, right
    var id: String { rawValue }
    var title: String {
        switch self {
        case .main1: return "Main colour"
        case .main2: return "2nd colour"
        case .main3: return "3rd colour"
        case .whole: return "Whole screen"
        case .top: return "Top of screen"
        case .bottom: return "Bottom of screen"
        case .left: return "Left side"
        case .right: return "Right side"
        }
    }
}

struct Light: Identifiable, Hashable, Codable {
    enum Kind: String, Codable { case wiz, yeelight, mi }
    let kind: Kind
    let ip: String
    var name: String
    var on = true
    var token: String? = nil   // Mi Home lights: the key from the Xiaomi account
    var deviceID: UInt32? = nil // Mi Home lights: the ID the key tool lists next to the key
    var follows: Follow? = nil  // nil: automatic (1st light the main colour, 2nd the next, ...)
    var id: String { kind.rawValue + "@" + ip }

    var brand: String {
        switch kind {
        case .wiz: return "Philips WiZ"
        case .yeelight: return "Mi / Yeelight"
        case .mi: return "Mi Home"
        }
    }
    var needsKey: Bool { kind == .mi && (token ?? "").isEmpty }
}

@MainActor
final class LightBus: ObservableObject {
    @Published private(set) var lights: [Light] = []
    @Published private(set) var scanning = false
    @Published private(set) var message: String?

    private let wiz = WizSocket()
    private var yeelights: [String: YeelightLink] = [:]
    private var mis: [String: MiioLink] = [:]
    private var lastLive = Date.distantPast

    init() {
        if let data = UserDefaults.standard.data(forKey: "lights"),
           let saved = try? JSONDecoder().decode([Light].self, from: data) {
            lights = saved
        }
    }

    // Looks at every address on this Wi-Fi for WiZ and Yeelight lights (a few seconds).
    func scan() async {
        guard !scanning else { return }
        scanning = true
        message = nil
        let hosts = LocalNet.hosts()
        guard !hosts.isEmpty else {
            scanning = false
            message = "Connect this iPhone to your home Wi-Fi, then scan again."
            return
        }
        async let wizFound = wiz.discover(hosts)
        async let yeeFound = YeelightLink.discover(hosts)
        async let miFound = MiioLink.discover(hosts)
        let (wizzes, yees, xiaomis) = await (wizFound, yeeFound, miFound)
        let newMi = xiaomis.filter { !yees.contains($0.key) && wizzes[$0.key] == nil }
        var all = lights
        for (ip, mac) in wizzes where !all.contains(where: { $0.kind == .wiz && $0.ip == ip }) {
            all.append(Light(kind: .wiz, ip: ip, name: "WiZ light " + String(mac.suffix(4)).uppercased()))
        }
        for ip in yees where !all.contains(where: { $0.kind == .yeelight && $0.ip == ip }) {
            all.append(Light(kind: .yeelight, ip: ip, name: "Mi light " + (ip.split(separator: ".").last.map(String.init) ?? "")))
        }
        for (ip, did) in newMi {
            if let index = all.firstIndex(where: { $0.kind == .mi && $0.ip == ip }) {
                all[index].deviceID = did
            } else if !all.contains(where: { $0.ip == ip }) {
                all.append(Light(kind: .mi, ip: ip, name: "Mi Home light " + (ip.split(separator: ".").last.map(String.init) ?? ""),
                                 deviceID: did))
            }
        }
        lights = all.sorted { $0.name < $1.name }
        save()
        scanning = false
        let found = wizzes.count + yees.count + newMi.count
        message = found == 0
            ? "No lights answered. Check they're on this Wi-Fi, and (WiZ) that local communication is allowed in the WiZ app."
            : "Found \(found) light\(found == 1 ? "" : "s")."
    }

    func forget(_ light: Light) {
        lights.removeAll { $0.id == light.id }
        save()
    }

    func setPower(_ light: Light, _ on: Bool) {
        guard let index = lights.firstIndex(where: { $0.id == light.id }) else { return }
        lights[index].on = on
        save()
        sendPower(light, on)
    }

    private func sendPower(_ light: Light, _ on: Bool) {
        switch light.kind {
        case .wiz: wiz.send(#"{"method":"setPilot","params":{"state":\#(on)}}"#, to: light.ip)
        case .yeelight: yeelight(light.ip).command("set_power", [on ? "on" : "off", "smooth", 300])
        case .mi: mi(light)?.power(on)
        }
    }

    // Saves a Mi Home light's key after checking the light answers with it. Returns a problem, or nil.
    func setKey(_ light: Light, _ key: String) async -> String? {
        let clean = key.lowercased().filter { !$0.isWhitespace }
        guard clean.count == 32, let link = MiioLink(ip: light.ip, token: clean) else {
            return MiError.badKey.errorDescription
        }
        do {
            try await link.test()
        } catch {
            return (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
        }
        mis[light.ip] = link
        if let index = lights.firstIndex(where: { $0.id == light.id }) {
            lights[index].token = clean
            save()
        }
        return nil
    }

    // Adds a Mi Home light by its address (from the key tool or Mi Home's device info) and key.
    func addMi(ip: String, key: String, name: String) async -> String? {
        let address = ip.trimmingCharacters(in: .whitespaces)
        guard address.split(separator: ".").count == 4 else { return "Type the light's IP address, like 192.168.1.23." }
        var light = lights.first(where: { $0.ip == address && $0.kind == .mi })
            ?? Light(kind: .mi, ip: address, name: name.isEmpty ? "Mi Home light" : name)
        let added = !lights.contains(where: { $0.id == light.id })
        if added { lights.append(light) }
        if let problem = await setKey(light, key) {
            if added { lights.removeAll { $0.id == light.id } }
            return problem
        }
        light.name = name.isEmpty ? light.name : name
        rename(light, light.name)
        return nil
    }

    // Flashes a light three times, to see which one it is.
    func blink(_ light: Light) {
        Task {
            for _ in 0..<3 {
                sendPower(light, false)
                try? await Task.sleep(nanoseconds: 450_000_000)
                sendPower(light, true)
                try? await Task.sleep(nanoseconds: 450_000_000)
            }
            if !light.on { sendPower(light, false) }
        }
    }

    func setFollow(_ light: Light, _ follow: Follow?) {
        guard let index = lights.firstIndex(where: { $0.id == light.id }) else { return }
        lights[index].follows = follow
        save()
    }

    // What a light follows; automatic gives the lights that are on the main, 2nd and 3rd colours in turn.
    func follow(of light: Light) -> Follow {
        if let follow = light.follows { return follow }
        let order = lights.filter { $0.on && !$0.needsKey }.firstIndex(where: { $0.id == light.id }) ?? 0
        return [Follow.main1, .main2, .main3][order % 3]
    }

    // One sync update: each light gets the colour of the part of the picture it follows.
    func apply(_ scene: [Follow: TVColor]) {
        guard Date().timeIntervalSince(lastLive) >= 1.0 / 12 else { return }
        lastLive = Date()
        for light in lights where light.on {
            guard let reading = scene[follow(of: light)] ?? scene[.whole] else { continue }
            send(light, r: reading.r, g: reading.g, b: reading.b, brightness: reading.brightness, live: true, white: reading.white)
        }
    }

    func rename(_ light: Light, _ name: String) {
        let trimmed = name.trimmingCharacters(in: .whitespaces)
        guard !trimmed.isEmpty, let index = lights.firstIndex(where: { $0.id == light.id }) else { return }
        lights[index].name = trimmed
        save()
    }

    func setAllPower(_ on: Bool) {
        for light in lights { setPower(light, on) }
    }

    // Colour (0-1 each) and brightness (0-1) for every light that's on. "live" is the TV sync:
    // at most 15 updates a second, sent the fastest way each light allows.
    // "white": the TV picture is near white/grey, so the lights show plain daylight white instead of a tint.
    // "temp": the white's colour temperature in kelvin (2700 warm, 5000 daylight).
    func setColor(r: Double, g: Double, b: Double, brightness: Double, live: Bool = false, white: Bool = false,
                  temp: Int = 5000) {
        if live {
            guard Date().timeIntervalSince(lastLive) >= 1.0 / 12 else { return }
            lastLive = Date()
        }
        for light in lights where light.on {
            send(light, r: r, g: g, b: b, brightness: brightness, live: live, white: white, temp: temp)
        }
    }

    private func send(_ light: Light, r: Double, g: Double, b: Double, brightness: Double, live: Bool, white: Bool,
                      temp: Int = 5000) {
        let red = Int((max(0, min(1, r)) * 255).rounded())
        let green = Int((max(0, min(1, g)) * 255).rounded())
        let blue = Int((max(0, min(1, b)) * 255).rounded())
        let dim = max(10, min(100, Int((brightness * 100).rounded())))
        switch light.kind {
        case .wiz:
            // Colours use only the colour LEDs (c and w off), so the white LEDs don't wash them out.
            let pilot = white
                ? #"{"method":"setPilot","params":{"state":true,"temp":\#(temp),"dimming":\#(dim)}}"#
                : #"{"method":"setPilot","params":{"state":true,"r":\#(red),"g":\#(green),"b":\#(blue),"c":0,"w":0,"dimming":\#(dim)}}"#
            wiz.send(pilot, to: light.ip)
        case .yeelight:
            let rgb = max(1, (red << 16) | (green << 8) | blue)
            yeelight(light.ip).command("set_scene", white ? ["ct", temp, max(1, dim)] : ["color", rgb, max(1, dim)], live: live)
        case .mi:
            mi(light)?.color(red: red, green: green, blue: blue, brightness: dim, live: live)
        }
    }

    // Live sync: Yeelight lamps switch to music mode so they can keep up.
    func startLive() {
        guard let me = LocalNet.wifiAddress()?.ip else { return }
        for light in lights where light.kind == .yeelight && light.on { yeelight(light.ip).startMusic(localIP: me) }
    }

    func stopLive() {
        for link in yeelights.values { link.stopMusic() }
    }

    private func mi(_ light: Light) -> MiioLink? {
        guard let token = light.token, !token.isEmpty else { return nil }
        if let link = mis[light.ip], link.tokenHex == token { return link }
        guard let link = MiioLink(ip: light.ip, token: token) else { return nil }
        mis[light.ip] = link
        return link
    }

    private func yeelight(_ ip: String) -> YeelightLink {
        if let link = yeelights[ip] { return link }
        let link = YeelightLink(ip: ip)
        yeelights[ip] = link
        return link
    }

    private func save() {
        if let data = try? JSONEncoder().encode(lights) { UserDefaults.standard.set(data, forKey: "lights") }
    }
}

// MARK: - WiZ (UDP 38899)

final class WizSocket: @unchecked Sendable {
    static let port: UInt16 = 38899
    private let fd: Int32
    private let queue = DispatchQueue(label: "lights.wiz")

    init() {
        fd = socket(AF_INET, SOCK_DGRAM, IPPROTO_UDP)
        var timeout = timeval(tv_sec: 0, tv_usec: 150_000)
        setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &timeout, socklen_t(MemoryLayout<timeval>.size))
    }

    deinit { Darwin.close(fd) }

    func send(_ json: String, to ip: String) {
        queue.async { self.sendNow(json, to: ip) }
    }

    private func sendNow(_ json: String, to ip: String) {
        var address = sockaddr_in()
        address.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        address.sin_family = sa_family_t(AF_INET)
        address.sin_port = Self.port.bigEndian
        guard inet_pton(AF_INET, ip, &address.sin_addr) == 1 else { return }
        let bytes = Array(json.utf8)
        _ = withUnsafePointer(to: &address) { pointer in
            pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) { sa in
                bytes.withUnsafeBytes { raw in
                    sendto(fd, raw.baseAddress, raw.count, 0, sa, socklen_t(MemoryLayout<sockaddr_in>.size))
                }
            }
        }
    }

    // Asks every address once (twice, for lights still waking), then gathers answers for 2 seconds.
    // Returns address → MAC.
    func discover(_ hosts: [String]) async -> [String: String] {
        await withCheckedContinuation { (continuation: CheckedContinuation<[String: String], Never>) in
            queue.async {
                let probe = #"{"method":"getPilot","params":{}}"#
                for _ in 0..<2 {
                    for ip in hosts { self.sendNow(probe, to: ip) }
                    usleep(150_000)
                }
                var found: [String: String] = [:]
                let deadline = Date().addingTimeInterval(2.0)
                var buffer = [UInt8](repeating: 0, count: 2048)
                while Date() < deadline {
                    var from = sockaddr_in()
                    var length = socklen_t(MemoryLayout<sockaddr_in>.size)
                    let count: Int = buffer.withUnsafeMutableBytes { raw in
                        withUnsafeMutablePointer(to: &from) { pointer in
                            pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) { sa in
                                recvfrom(self.fd, raw.baseAddress, raw.count, 0, sa, &length)
                            }
                        }
                    }
                    guard count > 0 else { continue }
                    let text = String(decoding: buffer[0..<count], as: UTF8.self)
                    guard text.contains("\"result\"") else { continue }
                    var name = [CChar](repeating: 0, count: Int(INET_ADDRSTRLEN))
                    inet_ntop(AF_INET, &from.sin_addr, &name, socklen_t(INET_ADDRSTRLEN))
                    let ip = String(cString: name)
                    found[ip] = Self.mac(in: text) ?? ip
                }
                continuation.resume(returning: found)
            }
        }
    }

    private static func mac(in text: String) -> String? {
        guard let range = text.range(of: #""mac":"([0-9a-fA-F]+)""#, options: .regularExpression) else { return nil }
        return String(text[range]).replacingOccurrences(of: "\"mac\":", with: "").replacingOccurrences(of: "\"", with: "")
    }
}

// MARK: - Yeelight (TCP 55443)

@MainActor
final class YeelightLink {
    let ip: String
    private var control: NWConnection?
    private var music: NWConnection?
    private var listener: NWListener?
    private var lastSlow = Date.distantPast
    private var nextID = 0

    init(ip: String) { self.ip = ip }

    // Sends one command. Live colour goes over music mode when it's up; otherwise at most once a
    // second (the lamp's own limit).
    func command(_ method: String, _ params: [Any], live: Bool = false) {
        nextID += 1
        let payload: [String: Any] = ["id": nextID, "method": method, "params": params]
        guard var data = try? JSONSerialization.data(withJSONObject: payload) else { return }
        data.append(contentsOf: Array("\r\n".utf8))
        if let music {
            music.send(content: data, completion: .idempotent)
            return
        }
        if live {
            guard Date().timeIntervalSince(lastSlow) >= 1.1 else { return }
            lastSlow = Date()
        }
        connection().send(content: data, completion: .idempotent)
    }

    func startMusic(localIP: String) {
        guard music == nil, listener == nil, let server = try? NWListener(using: .tcp) else { return }
        listener = server
        server.newConnectionHandler = { [weak self] incoming in
            MainActor.assumeIsolated {
                incoming.start(queue: .main)
                self?.music = incoming
            }
        }
        server.stateUpdateHandler = { [weak self] state in
            MainActor.assumeIsolated {
                guard case .ready = state, let port = server.port?.rawValue else { return }
                self?.command("set_music", [1, localIP, Int(port)])
            }
        }
        server.start(queue: .main)
    }

    func stopMusic() {
        if music != nil { command("set_music", [0]) }
        music?.cancel()
        music = nil
        listener?.cancel()
        listener = nil
    }

    private func connection() -> NWConnection {
        if let control { return control }
        let fresh = NWConnection(host: NWEndpoint.Host(ip), port: 55443, using: .tcp)
        fresh.stateUpdateHandler = { [weak self] state in
            MainActor.assumeIsolated {
                switch state {
                case .failed, .cancelled: if self?.control === fresh { self?.control = nil }
                default: break
                }
            }
        }
        fresh.start(queue: .main)
        control = fresh
        return fresh
    }

    // A Yeelight answers on TCP 55443 once LAN Control is on. Every address is tried at once.
    nonisolated static func discover(_ hosts: [String]) async -> [String] {
        await withTaskGroup(of: String?.self) { group in
            for ip in hosts { group.addTask { await answers(ip) ? ip : nil } }
            var found: [String] = []
            for await ip in group { if let ip { found.append(ip) } }
            return found
        }
    }

    nonisolated private static func answers(_ ip: String) async -> Bool {
        await withCheckedContinuation { (continuation: CheckedContinuation<Bool, Never>) in
            let tcp = NWProtocolTCP.Options()
            tcp.connectionTimeout = 2
            let probe = NWConnection(host: NWEndpoint.Host(ip), port: 55443, using: NWParameters(tls: nil, tcp: tcp))
            let once = Once()
            probe.stateUpdateHandler = { state in
                switch state {
                case .ready:
                    if once.take() { probe.cancel(); continuation.resume(returning: true) }
                case .failed, .waiting:
                    if once.take() { probe.cancel(); continuation.resume(returning: false) }
                default:
                    break
                }
            }
            probe.start(queue: .global())
            DispatchQueue.global().asyncAfter(deadline: .now() + 2.5) {
                if once.take() { probe.cancel(); continuation.resume(returning: false) }
            }
        }
    }
}

// Lets exactly one of several callbacks finish something.
final class Once: @unchecked Sendable {
    private var done = false
    private let lock = NSLock()

    func take() -> Bool {
        lock.lock()
        defer { lock.unlock() }
        if done { return false }
        done = true
        return true
    }
}

// MARK: - This iPhone on the Wi-Fi

enum LocalNet {
    // The iPhone's Wi-Fi address and netmask.
    static func wifiAddress() -> (ip: String, address: UInt32, mask: UInt32)? {
        var list: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&list) == 0, let first = list else { return nil }
        defer { freeifaddrs(list) }
        var cursor: UnsafeMutablePointer<ifaddrs>? = first
        while let entry = cursor {
            defer { cursor = entry.pointee.ifa_next }
            guard String(cString: entry.pointee.ifa_name) == "en0",
                  let address = entry.pointee.ifa_addr, address.pointee.sa_family == UInt8(AF_INET),
                  let netmask = entry.pointee.ifa_netmask else { continue }
            let ip = address.withMemoryRebound(to: sockaddr_in.self, capacity: 1) { UInt32(bigEndian: $0.pointee.sin_addr.s_addr) }
            let mask = netmask.withMemoryRebound(to: sockaddr_in.self, capacity: 1) { UInt32(bigEndian: $0.pointee.sin_addr.s_addr) }
            return (text(ip), ip, mask)
        }
        return nil
    }

    // Every other address on the Wi-Fi (at most the 254 around this iPhone).
    static func hosts() -> [String] {
        guard let wifi = wifiAddress() else { return [] }
        let mask = max(wifi.mask, 0xFFFF_FF00)
        let network = wifi.address & mask
        let span = UInt32(~mask)
        guard span > 1 else { return [] }
        return (1..<span).map { network + $0 }.filter { $0 != wifi.address }.map(text)
    }

    static func text(_ value: UInt32) -> String {
        "\(value >> 24 & 255).\(value >> 16 & 255).\(value >> 8 & 255).\(value & 255)"
    }
}
