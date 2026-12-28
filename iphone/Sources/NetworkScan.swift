import Foundation
import Network

// Everything on this Wi-Fi: each address is knocked on at a few well-known ports, and Bonjour names are matched
// to addresses. What a device is comes from what answers (a Sony TV on 20060, a Chromecast on 8009, ...).
struct NetDevice: Identifiable, Hashable {
    enum Kind: String {
        case tv, light, mac, cast, appleTV, phone, speaker, printer, camera, homekit, hub, computer, router, other

        var title: String {
            switch self {
            case .tv: return "Sony TV"
            case .light: return "Light"
            case .mac: return "Mac with TV Remote Helper"
            case .cast: return "Chromecast / Google TV"
            case .appleTV: return "Apple TV / AirPlay"
            case .phone: return "iPhone / iPad"
            case .speaker: return "Speaker"
            case .printer: return "Printer"
            case .camera: return "Camera"
            case .homekit: return "HomeKit accessory"
            case .hub: return "Smart home hub"
            case .computer: return "Computer"
            case .router: return "Router"
            case .other: return "Device"
            }
        }
        var symbol: String {
            switch self {
            case .tv: return "tv"
            case .light: return "lightbulb"
            case .mac: return "laptopcomputer"
            case .cast: return "tv.badge.wifi"
            case .appleTV: return "appletv"
            case .phone: return "iphone"
            case .speaker: return "hifispeaker"
            case .printer: return "printer"
            case .camera: return "web.camera"
            case .homekit: return "house"
            case .hub: return "point.3.connected.trianglepath.dotted"
            case .computer: return "desktopcomputer"
            case .router: return "wifi.router"
            case .other: return "circle.dotted"
            }
        }
        // What this app can do with it now.
        var controllable: Bool { [.tv, .light, .mac].contains(self) }
        var order: Int {
            [Kind.light, .tv, .mac, .cast, .appleTV, .speaker, .homekit, .hub, .camera, .printer, .computer, .phone,
             .router, .other].firstIndex(of: self) ?? 99
        }
    }

    let ip: String
    var name: String?
    var kind: Kind
    var ports: Set<UInt16> = []   // 0: answered, but no known port open
    var services: Set<String> = []
    var id: String { ip }
}

@MainActor
final class NetworkScan: ObservableObject {
    @Published private(set) var devices: [NetDevice] = []
    @Published private(set) var scanning = false
    @Published private(set) var progress = 0.0
    @Published private(set) var lastScan: Date?
    @Published private(set) var network: String?

    static let ports: [UInt16] = [20060, 8009, 7000, 62078, 1400, 631, 9100, 554, 445, 22, 80, 443, 8080]
    static let bonjour = ["_googlecast._tcp", "_airplay._tcp", "_hap._tcp", "_ipp._tcp", "_printer._tcp", "_sonos._tcp",
                          "_spotify-connect._tcp", "_hue._tcp", "_shelly._tcp", "_smb._tcp", "_companion-link._tcp",
                          "_raop._tcp", "_matter._tcp", "_tvmac._udp"]

    // lights: addresses the lamp scan found (WiZ and Yeelight), named as they are in Lights.
    func scan(lights: [String: String]) async {
        guard !scanning else { return }
        scanning = true
        progress = 0
        network = TVFinder.network()
        defer { scanning = false; lastScan = Date() }

        async let named = browse()
        let hosts = LocalNet.hosts()
        var open: [String: Set<UInt16>] = [:]
        let batch = 24
        var done = 0
        for start in stride(from: 0, to: hosts.count, by: batch) {
            let slice = Array(hosts[start..<min(start + batch, hosts.count)])
            let found = await withTaskGroup(of: (String, Set<UInt16>).self) { group in
                for ip in slice { group.addTask { (ip, await Self.openPorts(ip)) } }
                var result: [(String, Set<UInt16>)] = []
                for await item in group where !item.1.isEmpty { result.append(item) }
                return result
            }
            for (ip, ports) in found { open[ip] = ports }
            done += slice.count
            progress = Double(done) / Double(max(1, hosts.count)) * 0.9
        }
        let names = await named
        progress = 1

        let gateway = LocalNet.wifiAddress().map { LocalNet.text(($0.address & max($0.mask, 0xFFFF_FF00)) + 1) }
        let me = LocalNet.wifiAddress()?.ip
        var all = Set(open.keys).union(names.keys).union(lights.keys)
        if let gateway { all.insert(gateway) }
        all = all.filter { !$0.hasPrefix("127.") && $0 != me }
        devices = all.map { ip in
            let ports = open[ip] ?? []
            let services = names[ip]?.services ?? []
            var device = NetDevice(ip: ip, name: lights[ip] ?? names[ip]?.name, kind: .other, ports: ports, services: services)
            device.kind = Self.classify(ip: ip, ports: ports, services: services, isLight: lights[ip] != nil,
                                        isGateway: ip == gateway)
            return device
        }
        .sorted { ($0.kind.order, Self.number($0.ip)) < ($1.kind.order, Self.number($1.ip)) }
    }

    static func classify(ip: String, ports: Set<UInt16>, services: Set<String>, isLight: Bool, isGateway: Bool) -> NetDevice.Kind {
        func has(_ s: String) -> Bool { services.contains(s) }
        if isLight { return .light }
        if isGateway { return .router }
        if ports.contains(20060) { return .tv }
        if has("_tvmac._udp") { return .mac }
        if ports.contains(8009) || has("_googlecast._tcp") { return .cast }
        if ports.contains(1400) || has("_sonos._tcp") || has("_spotify-connect._tcp") && !has("_airplay._tcp") { return .speaker }
        if has("_hue._tcp") || has("_matter._tcp") || has("_shelly._tcp") { return .hub }
        if has("_hap._tcp") && !has("_airplay._tcp") { return .homekit }
        if has("_airplay._tcp") || has("_raop._tcp") || ports.contains(7000) {
            return ports.contains(62078) ? .phone : .appleTV
        }
        if ports.contains(62078) || has("_companion-link._tcp") { return .phone }
        if ports.contains(631) || ports.contains(9100) || has("_ipp._tcp") || has("_printer._tcp") { return .printer }
        if ports.contains(554) { return .camera }
        if ports.contains(445) || ports.contains(22) || has("_smb._tcp") { return .computer }
        return .other
    }

    private static func number(_ ip: String) -> Int { Int(ip.split(separator: ".").last ?? "") ?? 0 }

    // Which of the ports answer at one address (all tried at once, about a second).
    // Port 0 in the answer means "something is there" (a port refused the knock) without any port open.
    nonisolated private static func openPorts(_ ip: String) async -> Set<UInt16> {
        await withTaskGroup(of: (UInt16, Knock).self) { group in
            for port in ports { group.addTask { (port, await knock(ip, port)) } }
            var open = Set<UInt16>()
            var alive = false
            for await (port, answer) in group {
                if answer == .open { open.insert(port) }
                if answer != .silent { alive = true }
            }
            if alive && open.isEmpty { open.insert(0) }
            return open
        }
    }

    enum Knock { case open, refused, silent }

    nonisolated private static func knock(_ ip: String, _ port: UInt16) async -> Knock {
        await withCheckedContinuation { (continuation: CheckedContinuation<Knock, Never>) in
            let tcp = NWProtocolTCP.Options()
            tcp.connectionTimeout = 1
            let probe = NWConnection(host: NWEndpoint.Host(ip), port: NWEndpoint.Port(rawValue: port)!,
                                     using: NWParameters(tls: nil, tcp: tcp))
            let once = Once()
            func finish(_ value: Knock) { if once.take() { probe.cancel(); continuation.resume(returning: value) } }
            probe.stateUpdateHandler = { state in
                switch state {
                case .ready: finish(.open)
                case .failed(let error), .waiting(let error):
                    if case .posix(let code) = error, code == .ECONNREFUSED { finish(.refused) } else { finish(.silent) }
                default: break
                }
            }
            probe.start(queue: .global())
            DispatchQueue.global().asyncAfter(deadline: .now() + 1.3) { finish(.silent) }
        }
    }

    // Bonjour: names and service types, by address (each service is resolved by connecting to it briefly).
    private func browse() async -> [String: (name: String, services: Set<String>)] {
        var found: [(service: String, name: String, endpoint: NWEndpoint)] = []
        var browsers: [NWBrowser] = []
        for type in Self.bonjour {
            let browser = NWBrowser(for: .bonjour(type: type, domain: nil), using: type.hasSuffix("_udp") ? .udp : .tcp)
            browser.browseResultsChangedHandler = { results, _ in
                MainActor.assumeIsolated {
                    for result in results {
                        if case .service(let name, _, _, _) = result.endpoint,
                           !found.contains(where: { $0.service == type && $0.name == name }) {
                            found.append((type, name, result.endpoint))
                        }
                    }
                }
            }
            browser.start(queue: .main)
            browsers.append(browser)
        }
        try? await Task.sleep(nanoseconds: 4_000_000_000)
        browsers.forEach { $0.cancel() }

        var byIP: [String: (name: String, services: Set<String>)] = [:]
        await withTaskGroup(of: (String, String, String?).self) { group in
            for item in found {
                group.addTask { (item.service, item.name, await Self.resolve(item.endpoint, udp: item.service.hasSuffix("_udp"))) }
            }
            for await (service, name, ip) in group {
                guard let ip else { continue }
                var entry = byIP[ip] ?? (name: Self.clean(name), services: [])
                entry.services.insert(service)
                byIP[ip] = entry
            }
        }
        return byIP
    }

    // "Living Room TV._googlecast" style names: the readable part. Chromecasts add an id after a dash.
    nonisolated private static func clean(_ name: String) -> String {
        var text = name
        if let at = text.firstIndex(of: "@") { text = String(text[text.index(after: at)...]) }   // AirPlay: "MAC@Name"
        return text.replacingOccurrences(of: "\\032", with: " ")
    }

    nonisolated private static func resolve(_ endpoint: NWEndpoint, udp: Bool) async -> String? {
        await withCheckedContinuation { (continuation: CheckedContinuation<String?, Never>) in
            let parameters: NWParameters = udp ? .udp : .tcp
            if let ip = parameters.defaultProtocolStack.internetProtocol as? NWProtocolIP.Options { ip.version = .v4 }
            let connection = NWConnection(to: endpoint, using: parameters)
            let once = Once()
            func finish(_ value: String?) { if once.take() { connection.cancel(); continuation.resume(returning: value) } }
            connection.stateUpdateHandler = { state in
                switch state {
                case .ready:
                    if case .hostPort(let host, _) = connection.currentPath?.remoteEndpoint {
                        var text = "\(host)"
                        if let percent = text.firstIndex(of: "%") { text = String(text[..<percent]) }
                        finish(text.contains(".") ? text : nil)
                    } else {
                        finish(nil)
                    }
                case .failed, .waiting: finish(nil)
                default: break
                }
            }
            connection.start(queue: .global())
            DispatchQueue.global().asyncAfter(deadline: .now() + 2.5) { finish(nil) }
        }
    }
}
