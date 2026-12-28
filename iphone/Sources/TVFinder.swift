import Foundation
import Network

// Finds a Sony TV on this Wi-Fi and wakes one that's asleep.
enum TVFinder {
    // Every address on this Wi-Fi that answers on Simple IP control's port (20060). Only Sony TVs listen there.
    static func find(among list: [String]? = nil) async -> [String] {
        let hosts = list ?? LocalNet.hosts()
        return await withTaskGroup(of: String?.self) { group in
            for ip in hosts { group.addTask { await answers(ip) ? ip : nil } }
            var found: [String] = []
            for await ip in group { if let ip { found.append(ip) } }
            return found.sorted()
        }
    }

    // Which Wi-Fi this is, as its network address ("192.168.0.0/24"), so each place keeps its own TV.
    static func network() -> String? {
        guard let wifi = LocalNet.wifiAddress() else { return nil }
        let mask = max(wifi.mask, 0xFFFF_FF00)
        return LocalNet.text(wifi.address & mask) + "/" + String(mask.nonzeroBitCount)
    }

    // Wake-on-LAN: 6 × 0xFF, then the TV's MAC 16 times. Sent to the TV's address and to the whole Wi-Fi.
    static func wake(mac: String, ip: String) {
        let hex = mac.lowercased().filter(\.isHexDigit)
        guard hex.count == 12 else { return }
        var bytes = [UInt8]()
        var index = hex.startIndex
        for _ in 0..<6 {
            let next = hex.index(index, offsetBy: 2)
            bytes.append(UInt8(hex[index..<next], radix: 16) ?? 0)
            index = next
        }
        let packet = [UInt8](repeating: 0xFF, count: 6) + Array([[UInt8]](repeating: bytes, count: 16).joined())
        var targets = [ip, "255.255.255.255"]
        if let wifi = LocalNet.wifiAddress() { targets.append(LocalNet.text(wifi.address | ~max(wifi.mask, 0xFFFF_FF00))) }
        let socket = Darwin.socket(AF_INET, SOCK_DGRAM, IPPROTO_UDP)
        guard socket >= 0 else { return }
        defer { close(socket) }
        var on: Int32 = 1
        setsockopt(socket, SOL_SOCKET, SO_BROADCAST, &on, socklen_t(MemoryLayout<Int32>.size))
        for target in targets {
            for port: UInt16 in [9, 7] {
                var address = sockaddr_in()
                address.sin_family = sa_family_t(AF_INET)
                address.sin_port = port.bigEndian
                inet_pton(AF_INET, target, &address.sin_addr)
                _ = withUnsafePointer(to: &address) { pointer in
                    pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                        sendto(socket, packet, packet.count, 0, $0, socklen_t(MemoryLayout<sockaddr_in>.size))
                    }
                }
            }
        }
    }

    nonisolated private static func answers(_ ip: String) async -> Bool {
        await withCheckedContinuation { (continuation: CheckedContinuation<Bool, Never>) in
            let tcp = NWProtocolTCP.Options()
            tcp.connectionTimeout = 2
            let probe = NWConnection(host: NWEndpoint.Host(ip), port: 20060, using: NWParameters(tls: nil, tcp: tcp))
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

// One of the TV's inputs: HDMI 1-4, with the name the TV gives it (the device plugged in) when it says.
struct TVInput: Identifiable, Hashable {
    let port: Int
    var label: String?
    var connected = true
    var id: Int { port }
    var title: String { label.map { "HDMI \(port) · \($0)" } ?? "HDMI \(port)" }
}

// What's wrong when the TV doesn't answer, and the one thing to do about it.
enum TVFix: Equatable {
    case wake       // it's on this Wi-Fi and we know its MAC: wake it
    case search     // look for it on this Wi-Fi again
    case setup      // it turned us away (IP control off) or there's nothing to go on
}
