import CommonCrypto
import CryptoKit
import Darwin
import Foundation
import Network

// Xiaomi's own local control ("miIO"), for Mi Home lights that have no LAN Control switch, such as the
// Yeelight-made Mi LED Smart Bulb on newer firmware. Everything stays on the home Wi-Fi: UDP port 54321,
// each message AES-encrypted with the light's 32-character key ("token") from your Xiaomi account.
// The light keeps working in Mi Home as before; nothing is reset or re-paired.
//
//   Hello:   a fixed 32-byte packet; the light answers with its device ID and its clock ("stamp").
//   Command: 32-byte header (magic 0x2131, length, 0, device ID, stamp, MD5 checksum) + the JSON
//            command, AES-128-CBC with key = MD5(token), iv = MD5(key + token).
enum MiError: LocalizedError {
    case noHello, noAnswer, badKey, device(String)
    var errorDescription: String? {
        switch self {
        case .noHello:
            return "Nothing answered at this IP address. The light may have a new address: tap Scan for lights, "
                + "then add the key on the light the scan finds (match it by its ID)."
        case .noAnswer:
            return "The light is there but ignored the key, so the key belongs to a different light. Match the light's "
                + "ID shown here with the ID in the key tool's list, and use the token on that line."
        case .badKey: return "That key isn't right: it should be 32 letters and numbers (0-9, a-f)."
        case .device(let text): return "The light said: \(text)"
        }
    }
}

@MainActor
final class MiioLink {
    nonisolated static let port: UInt16 = 54321
    nonisolated static let hello: [UInt8] = [0x21, 0x31, 0x00, 0x20] + [UInt8](repeating: 0xFF, count: 28)

    let ip: String
    let tokenHex: String
    private let token: [UInt8]
    private let key: [UInt8]
    private let iv: [UInt8]

    private var connection: NWConnection?
    private(set) var deviceID: UInt32 = 0
    private var deviceStamp: UInt32 = 0
    private var helloAt = Date.distantPast
    private var helloWaiters: [CheckedContinuation<Bool, Never>] = []
    private var helloRound = 0
    private var replies: [Int: CheckedContinuation<Any?, Error>] = [:]
    private var nextID = Int.random(in: 1_000...9_000)
    private var lastLive = Date.distantPast
    private var sceneWorks = true

    init?(ip: String, token hex: String) {
        guard let bytes = MiioLink.bytes(hex: hex), bytes.count == 16 else { return nil }
        self.ip = ip
        tokenHex = hex
        token = bytes
        key = MiioLink.md5(bytes)
        iv = MiioLink.md5(key + bytes)
    }

    // MARK: Light commands

    func power(_ on: Bool) {
        fire("set_power", [on ? "on" : "off", "smooth", 400])
    }

    // Colour (0-255 each) and brightness (1-100). Live updates go at most twice a second: these lights
    // turn away commands that come faster, and a smooth fade between them looks continuous anyway.
    func color(red: Int, green: Int, blue: Int, brightness: Int, live: Bool) {
        if live {
            guard Date().timeIntervalSince(lastLive) >= 0.5 else { return }
            lastLive = Date()
        }
        let rgb = max(1, (red << 16) | (green << 8) | blue)
        let dim = max(1, min(100, brightness))
        if sceneWorks {
            Task {
                do { _ = try await self.call("set_scene", ["color", rgb, dim]) }
                catch MiError.device(_) { self.sceneWorks = false; self.color(red: red, green: green, blue: blue, brightness: brightness, live: false) }
                catch {}
            }
        } else {
            fire("set_rgb", [rgb, "smooth", live ? 450 : 300])
            fire("set_bright", [dim, "smooth", live ? 450 : 300])
        }
    }

    // Checks the key works: asks the light whether it's on.
    func test() async throws {
        _ = try await call("get_prop", ["power"])
    }

    private func fire(_ method: String, _ params: [Any]) {
        Task { _ = try? await self.call(method, params) }
    }

    // MARK: Protocol

    func call(_ method: String, _ params: [Any]) async throws -> Any? {
        guard await handshake() else { throw MiError.noHello }
        nextID += 1
        let id = nextID
        let payload: [String: Any] = ["id": id, "method": method, "params": params]
        guard let json = try? JSONSerialization.data(withJSONObject: payload),
              let packet = packet([UInt8](json) + [0]) else { throw MiError.badKey }
        return try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Any?, Error>) in
            replies[id] = continuation
            connection?.send(content: packet, completion: .idempotent)
            Task {
                try? await Task.sleep(nanoseconds: 2_500_000_000)
                self.replies.removeValue(forKey: id)?.resume(throwing: MiError.noAnswer)
            }
        }
    }

    // The light's clock and ID, refreshed every minute.
    private func handshake() async -> Bool {
        if deviceID != 0, Date().timeIntervalSince(helloAt) < 60 { return true }
        let link = open()
        return await withCheckedContinuation { (continuation: CheckedContinuation<Bool, Never>) in
            helloWaiters.append(continuation)
            guard helloWaiters.count == 1 else { return }
            helloRound += 1
            let round = helloRound
            link.send(content: Data(Self.hello), completion: .idempotent)
            Task {
                try? await Task.sleep(nanoseconds: 2_000_000_000)
                if self.helloRound == round { self.finishHello(false) }
            }
        }
    }

    private func finishHello(_ ok: Bool) {
        helloRound += 1
        let waiting = helloWaiters
        helloWaiters = []
        for waiter in waiting { waiter.resume(returning: ok) }
    }

    private func open() -> NWConnection {
        if let connection { return connection }
        let fresh = NWConnection(host: NWEndpoint.Host(ip), port: NWEndpoint.Port(rawValue: Self.port)!, using: .udp)
        fresh.stateUpdateHandler = { [weak self] state in
            MainActor.assumeIsolated {
                switch state {
                case .failed, .cancelled:
                    if self?.connection === fresh { self?.connection = nil; self?.deviceID = 0 }
                default: break
                }
            }
        }
        fresh.start(queue: .main)
        connection = fresh
        receive(fresh)
        return fresh
    }

    private func receive(_ link: NWConnection) {
        link.receiveMessage { [weak self] data, _, _, error in
            MainActor.assumeIsolated {
                guard let self, self.connection === link else { return }
                if let data { self.handle([UInt8](data)) }
                if error == nil { self.receive(link) }
            }
        }
    }

    private func handle(_ data: [UInt8]) {
        guard data.count >= 32, data[0] == 0x21, data[1] == 0x31 else { return }
        deviceID = Self.be32(data, 8)
        deviceStamp = Self.be32(data, 12)
        helloAt = Date()
        if data.count == 32 { finishHello(true); return }
        guard let plain = crypt(Array(data[32...]), encrypt: false) else { return }
        let trimmed = Data(plain.prefix { $0 != 0 })
        guard let json = (try? JSONSerialization.jsonObject(with: trimmed)) as? [String: Any],
              let id = json["id"] as? Int, let waiter = replies.removeValue(forKey: id) else { return }
        if let error = json["error"] {
            let text = (error as? [String: Any])?["message"] as? String ?? "\(error)"
            waiter.resume(throwing: MiError.device(text))
        } else {
            waiter.resume(returning: json["result"])
        }
    }

    private func packet(_ json: [UInt8]) -> Data? {
        guard let body = crypt(json, encrypt: true) else { return nil }
        let stamp = deviceStamp &+ UInt32(max(0, Date().timeIntervalSince(helloAt))) &+ 1
        var header: [UInt8] = [0x21, 0x31]
        header += Self.be(UInt32(32 + body.count), bytes: 2)
        header += [0, 0, 0, 0]
        header += Self.be(deviceID, bytes: 4)
        header += Self.be(stamp, bytes: 4)
        header += token
        let sum = Self.md5(header + body)
        header.replaceSubrange(16..<32, with: sum)
        return Data(header + body)
    }

    private func crypt(_ input: [UInt8], encrypt: Bool) -> [UInt8]? {
        var output = [UInt8](repeating: 0, count: input.count + kCCBlockSizeAES128)
        var moved = 0
        let status = CCCrypt(CCOperation(encrypt ? kCCEncrypt : kCCDecrypt), CCAlgorithm(kCCAlgorithmAES128),
                             CCOptions(kCCOptionPKCS7Padding), key, key.count, iv, input, input.count,
                             &output, output.count, &moved)
        guard status == kCCSuccess else { return nil }
        return Array(output.prefix(moved))
    }

    // MARK: Finding miIO devices on the Wi-Fi

    // Sends the hello to every address; whatever answers is a Xiaomi device.
    // Returns address → device ID (the same "ID" the key tool lists next to each token).
    nonisolated static func discover(_ hosts: [String]) async -> [String: UInt32] {
        await withCheckedContinuation { (continuation: CheckedContinuation<[String: UInt32], Never>) in
            DispatchQueue.global().async {
                let fd = socket(AF_INET, SOCK_DGRAM, IPPROTO_UDP)
                guard fd >= 0 else { continuation.resume(returning: [:]); return }
                defer { Darwin.close(fd) }
                var timeout = timeval(tv_sec: 0, tv_usec: 150_000)
                setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &timeout, socklen_t(MemoryLayout<timeval>.size))
                for _ in 0..<2 {
                    for ip in hosts {
                        var address = sockaddr_in()
                        address.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
                        address.sin_family = sa_family_t(AF_INET)
                        address.sin_port = MiioLink.port.bigEndian
                        guard inet_pton(AF_INET, ip, &address.sin_addr) == 1 else { continue }
                        _ = withUnsafePointer(to: &address) { pointer in
                            pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) { sa in
                                MiioLink.hello.withUnsafeBytes { raw in
                                    sendto(fd, raw.baseAddress, raw.count, 0, sa, socklen_t(MemoryLayout<sockaddr_in>.size))
                                }
                            }
                        }
                    }
                    usleep(150_000)
                }
                var found: [String: UInt32] = [:]
                let deadline = Date().addingTimeInterval(2.0)
                var buffer = [UInt8](repeating: 0, count: 256)
                while Date() < deadline {
                    var from = sockaddr_in()
                    var length = socklen_t(MemoryLayout<sockaddr_in>.size)
                    let count: Int = buffer.withUnsafeMutableBytes { raw in
                        withUnsafeMutablePointer(to: &from) { pointer in
                            pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) { sa in
                                recvfrom(fd, raw.baseAddress, raw.count, 0, sa, &length)
                            }
                        }
                    }
                    guard count >= 32, buffer[0] == 0x21, buffer[1] == 0x31 else { continue }
                    var name = [CChar](repeating: 0, count: Int(INET_ADDRSTRLEN))
                    inet_ntop(AF_INET, &from.sin_addr, &name, socklen_t(INET_ADDRSTRLEN))
                    found[String(cString: name)] = MiioLink.be32(buffer, 8)
                }
                continuation.resume(returning: found)
            }
        }
    }

    // MARK: Bytes

    nonisolated static func bytes(hex: String) -> [UInt8]? {
        let clean = hex.lowercased().filter { !$0.isWhitespace }
        guard clean.count % 2 == 0, clean.allSatisfy({ $0.isHexDigit }) else { return nil }
        var out: [UInt8] = []
        var index = clean.startIndex
        while index < clean.endIndex {
            let next = clean.index(index, offsetBy: 2)
            guard let byte = UInt8(clean[index..<next], radix: 16) else { return nil }
            out.append(byte)
            index = next
        }
        return out
    }

    private static func md5(_ data: [UInt8]) -> [UInt8] {
        Array(Insecure.MD5.hash(data: Data(data)))
    }

    nonisolated private static func be32(_ data: [UInt8], _ at: Int) -> UInt32 {
        UInt32(data[at]) << 24 | UInt32(data[at + 1]) << 16 | UInt32(data[at + 2]) << 8 | UInt32(data[at + 3])
    }

    private static func be(_ value: UInt32, bytes: Int) -> [UInt8] {
        (0..<bytes).reversed().map { UInt8(truncatingIfNeeded: value >> (8 * UInt32($0))) }
    }
}
