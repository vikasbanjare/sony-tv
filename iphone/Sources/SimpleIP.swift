import Foundation
import Network

// Sony's "Simple IP control": a TCP connection to port 20060 on the TV, no key needed. Every message
// is 24 bytes: "*S", a type (C control, E enquiry, A answer, N notify), a four-letter command, a
// 16-character parameter, and a line feed. For example, Home is "*SCIRCC0000000000000006\n".
// Turn it on at the TV: Settings → Network & Internet → Home network → IP control → Simple IP control.
@MainActor
final class SimpleIP {
    var onNotify: ((String, String) -> Void)?   // command, value: the TV telling us something changed

    private(set) var host = ""
    private var connection: NWConnection?
    private var opening: [CheckedContinuation<Void, Error>] = []
    private var waiting: [(id: Int, command: String, continuation: CheckedContinuation<String, Error>)] = []
    private var buffer = Data()
    private var nextID = 0

    func use(_ newHost: String) {
        guard newHost != host else { return }
        host = newHost
        close(BraviaError.noAnswer)
    }

    // Sends a control message ("C"). The answer, when it comes, is not waited for.
    func control(_ command: String, _ parameter: String) async throws {
        let connection = try await open()
        let message = "*SC" + command + parameter + "\n"
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            connection.send(content: Data(message.utf8), completion: .contentProcessed { [weak self] error in
                if let error {
                    MainActor.assumeIsolated { self?.close(error) }
                    continuation.resume(throwing: error)
                } else {
                    continuation.resume()
                }
            })
        }
    }

    // Asks the TV something ("E") and returns the 16-character answer.
    func enquire(_ command: String, _ parameter: String = String(repeating: "#", count: 16)) async throws -> String {
        let connection = try await open()
        nextID += 1
        let id = nextID
        let message = "*SE" + command + parameter + "\n"
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 3_000_000_000)
            self.expire(id)
        }
        return try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<String, Error>) in
            self.waiting.append((id: id, command: command, continuation: continuation))
            connection.send(content: Data(message.utf8), completion: .contentProcessed { _ in })
        }
    }

    func close(_ error: Error) {
        let old = connection
        connection = nil
        buffer = Data()
        let openers = opening
        opening = []
        openers.forEach { $0.resume(throwing: error) }
        let askers = waiting
        waiting = []
        askers.forEach { $0.continuation.resume(throwing: error) }
        old?.cancel()
    }

    // MARK: - Connection

    private func open() async throws -> NWConnection {
        guard !host.isEmpty else { throw BraviaError.noAnswer }
        if let ready = connection, ready.state == .ready { return ready }
        if connection == nil {
            let tcp = NWProtocolTCP.Options()
            tcp.connectionTimeout = 3
            let fresh = NWConnection(host: NWEndpoint.Host(host), port: 20060, using: NWParameters(tls: nil, tcp: tcp))
            connection = fresh
            fresh.stateUpdateHandler = { [weak self] state in
                MainActor.assumeIsolated { self?.changed(state, of: fresh) }
            }
            fresh.start(queue: .main)
        }
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            self.opening.append(continuation)
        }
        guard let ready = connection else { throw BraviaError.noAnswer }
        return ready
    }

    private func changed(_ state: NWConnection.State, of which: NWConnection) {
        guard connection === which else { return }
        switch state {
        case .ready:
            let openers = opening
            opening = []
            openers.forEach { $0.resume() }
            receive(on: which)
        case .failed(let error), .waiting(let error):
            close(error)
        case .cancelled:
            close(BraviaError.noAnswer)
        default:
            break
        }
    }

    private func receive(on which: NWConnection) {
        which.receive(minimumIncompleteLength: 1, maximumLength: 1024) { [weak self] data, _, isComplete, error in
            MainActor.assumeIsolated {
                guard let self, self.connection === which else { return }
                if let data, !data.isEmpty {
                    self.buffer.append(data)
                    self.parse()
                }
                if let error {
                    self.close(error)
                } else if isComplete {
                    self.close(BraviaError.noAnswer)
                } else {
                    self.receive(on: which)
                }
            }
        }
    }

    // Splits what came in into 24-byte messages: answers go to whoever asked, notices to onNotify.
    private func parse() {
        while let end = buffer.firstIndex(of: 0x0A) {
            let line = String(decoding: buffer[buffer.startIndex..<end], as: UTF8.self)
            buffer.removeSubrange(buffer.startIndex...end)
            let chars = Array(line)
            guard chars.count == 23, chars[0] == "*", chars[1] == "S" else { continue }
            let type = chars[2]
            let command = String(chars[3..<7])
            let value = String(chars[7..<23])
            if type == "A", let index = waiting.firstIndex(where: { $0.command == command }) {
                waiting.remove(at: index).continuation.resume(returning: value)
            } else if type == "N" {
                onNotify?(command, value)
            }
        }
    }

    private func expire(_ id: Int) {
        guard let index = waiting.firstIndex(where: { $0.id == id }) else { return }
        waiting.remove(at: index).continuation.resume(throwing: BraviaError.noAnswer)
    }
}
