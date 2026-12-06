import Foundation

// Shared by the app and its widgets: the remote's buttons and their Simple IP control codes, and the
// errors talking to the TV can end in.

// One button on the remote, with its code in Sony's Simple IP control (setIrccCode).
enum RemoteKey {
    case up, down, left, right, ok, back, home, options, input, volumeUp, volumeDown, mute, play, pause, rewind, forward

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
        case .forward: return 77
        case .play: return 78
        case .rewind: return 79
        case .pause: return 84
        case .input: return 101
        }
    }
}

extension RemoteKey {
    // The 16-digit parameter Simple IP control expects, e.g. Home → "0000000000000006".
    var parameter: String {
        let digits = String(code)
        return String(repeating: "0", count: max(0, 16 - digits.count)) + digits
    }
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
