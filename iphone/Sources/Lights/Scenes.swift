import AppIntents
import Foundation

// MARK: - The bulbs' own scenes

// Scenes built into Philips WiZ bulbs (setPilot sceneId); most animate, at a speed of 10-200. Yeelights get the
// scene's main colour instead. Wake-up and Bedtime (timed fades) are left out.
struct WizScene: Identifiable, Hashable {
    let id: Int
    let name: String
    let colours: [UInt32]

    var rgb: (Double, Double, Double) {
        let c = colours[0]
        return (Double(c >> 16 & 255) / 255, Double(c >> 8 & 255) / 255, Double(c & 255) / 255)
    }

    static func find(_ id: Int) -> WizScene? { (all + routines).first { $0.id == id } }

    // Timed scenes the bulb runs by itself: a slow fade to off, and a slow sunrise (about 30 minutes each).
    static let bedtime = WizScene(id: 10, name: "Bedtime fade", colours: [0xFF8A3D, 0x3A1400])
    static let wakeUp = WizScene(id: 9, name: "Wake-up glow", colours: [0xFFB36B, 0xFFE9C9])
    static let routines = [bedtime, wakeUp]

    // The first six show; the rest behind "All".
    static let all: [WizScene] = [
        WizScene(id: 5, name: "Fireplace", colours: [0xFF6A1A, 0xB32800]),
        WizScene(id: 29, name: "Candlelight", colours: [0xFFA040, 0xC85A10]),
        WizScene(id: 3, name: "Sunset", colours: [0xFF7A3D, 0xE8456B]),
        WizScene(id: 1, name: "Ocean", colours: [0x1E6FD9, 0x2BC4C9]),
        WizScene(id: 33, name: "Diwali", colours: [0xFF9A1A, 0xE03A6E]),
        WizScene(id: 4, name: "Party", colours: [0xFF2D95, 0x6B5CFF]),
        WizScene(id: 2, name: "Romance", colours: [0xE0457B, 0x9B2D6F]),
        WizScene(id: 6, name: "Cozy", colours: [0xFFB066, 0xE07A2E]),
        WizScene(id: 7, name: "Forest", colours: [0x2E9E4F, 0x9ACD32]),
        WizScene(id: 8, name: "Pastel", colours: [0xF7A8C8, 0xA8D8F7]),
        WizScene(id: 14, name: "Night light", colours: [0xFF9A3D, 0x7A3000]),
        WizScene(id: 16, name: "Relax", colours: [0xFFC48A, 0xF29A57]),
        WizScene(id: 15, name: "Focus", colours: [0xF2F6FF, 0xCFDCFF]),
        WizScene(id: 18, name: "TV time", colours: [0x6E5CFF, 0x2E3C8F]),
        WizScene(id: 23, name: "Deep dive", colours: [0x1B3FA8, 0x0E6E8C]),
        WizScene(id: 24, name: "Jungle", colours: [0x2EB84A, 0x0E7A52]),
        WizScene(id: 25, name: "Mojito", colours: [0x7AE04A, 0x2EC9A0]),
        WizScene(id: 26, name: "Club", colours: [0xD12EFF, 0x2E6BFF]),
        WizScene(id: 31, name: "Pulse", colours: [0xFF4FA0, 0x4F8AFF]),
        WizScene(id: 20, name: "Spring", colours: [0x9BE37A, 0xF7D35C]),
        WizScene(id: 21, name: "Summer", colours: [0xFFD23D, 0xFF8A2E]),
        WizScene(id: 22, name: "Fall", colours: [0xE3742E, 0xB8461E]),
        WizScene(id: 27, name: "Christmas", colours: [0xE02E2E, 0x2EA84A]),
        WizScene(id: 28, name: "Halloween", colours: [0xFF7A1A, 0x7A2BB8]),
        WizScene(id: 32, name: "Steampunk", colours: [0xC8823A, 0x6E4A2A]),
        WizScene(id: 30, name: "Golden white", colours: [0xFFD080, 0xFFB050]),
        WizScene(id: 11, name: "Warm white", colours: [0xFFD9A0, 0xFFC27A]),
        WizScene(id: 12, name: "Daylight", colours: [0xFFF4E0, 0xE6EEFF]),
    ]
}

// MARK: - Scenes you save

// How each lamp was set when the scene was saved. "key" is the lamp's MAC (WiZ) or its id.
struct LampShot: Codable, Hashable {
    let key: String
    var on: Bool
    var level: Int
    var kelvin: Int?
    var hue: Double?
    var saturation: Double?
    var sceneId: Int?
    var speed: Int?
}

struct SavedScene: Codable, Hashable, Identifiable {
    var name: String
    var lamps: [LampShot]
    var id: String { name }
}

// MARK: - Moments: the TV and the lights together

enum MomentID: String, AppEnum, CaseIterable, Codable, Identifiable {
    case movie, gaming, bedtime

    static let typeDisplayRepresentation: TypeDisplayRepresentation = "Moment"
    static let caseDisplayRepresentations: [MomentID: DisplayRepresentation] = [
        .movie: "Movie night", .gaming: "Gaming", .bedtime: "Bedtime",
    ]

    var id: String { rawValue }
    var title: String {
        switch self {
        case .movie: return "Movie night"
        case .gaming: return "Gaming"
        case .bedtime: return "Bedtime"
        }
    }
    var symbol: String {
        switch self {
        case .movie: return "popcorn"
        case .gaming: return "gamecontroller"
        case .bedtime: return "moon"
        }
    }
}

struct Moment: Codable, Equatable {
    enum TVPlan: String, Codable, CaseIterable { case leave, on, off }

    var tv: TVPlan
    var appTitle: String?
    var appPackage: String?
    var input: Int?
    var pictureMode: String?
    // "leave", "off", "white:2700", "colour:225", "scene:5" or "saved:<name>".
    var lights: String
    var level: Int

    static func defaults(_ id: MomentID) -> Moment {
        switch id {
        case .movie:
            return Moment(tv: .on, appTitle: "Netflix", appPackage: "com.netflix.ninja", pictureMode: "cinema",
                          lights: "white:2200", level: 25)
        case .gaming:
            return Moment(tv: .on, input: 1, pictureMode: "game", lights: "colour:225", level: 45)
        case .bedtime:
            return Moment(tv: .off, lights: "scene:14", level: 10)
        }
    }

    static func load(_ id: MomentID) -> Moment {
        guard let data = UserDefaults.standard.data(forKey: "moment." + id.rawValue),
              let moment = try? JSONDecoder().decode(Moment.self, from: data) else { return defaults(id) }
        return moment
    }

    func save(_ id: MomentID) {
        if let data = try? JSONEncoder().encode(self) { UserDefaults.standard.set(data, forKey: "moment." + id.rawValue) }
    }

    // "Netflix · warm 25%" for the card.
    var summary: String {
        var parts: [String] = []
        switch tv {
        case .off: parts.append("TV off")
        case .on: parts.append(appTitle ?? input.map { "HDMI \($0)" } ?? "TV on")
        case .leave: break
        }
        parts.append(Moment.lightsName(lights) + (lights == "off" || lights == "leave" ? "" : " \(level)%"))
        return parts.joined(separator: " · ")
    }

    static func lightsName(_ code: String) -> String {
        let parts = code.split(separator: ":", maxSplits: 1).map(String.init)
        switch parts.first {
        case "off": return "Lights off"
        case "white": return (Int(parts.last ?? "") ?? 2700) < 3500 ? "Warm white" : "Daylight"
        case "colour":
            let hue = Double(parts.last ?? "") ?? 0
            return hue < 20 || hue >= 340 ? "Red" : hue < 45 ? "Orange" : hue < 70 ? "Yellow" : hue < 160 ? "Green"
                : hue < 200 ? "Cyan" : hue < 250 ? "Blue" : hue < 300 ? "Purple" : "Pink"
        case "scene": return WizScene.find(Int(parts.last ?? "") ?? 0)?.name ?? "Scene"
        case "saved": return parts.last ?? "Saved scene"
        default: return "Lights as they are"
        }
    }
}

// Runs a moment: lights first (instant), then the TV (it can take a few seconds to wake).
@MainActor
enum MomentRunner {
    static func run(_ id: MomentID, bus: LightBus? = nil) async {
        let moment = Moment.load(id)
        apply(moment, to: bus ?? LightBus())
        let tv = Bravia()
        switch moment.tv {
        case .leave:
            break
        case .off:
            await tv.connect(searchIfLost: false)
            if tv.state == .on { tv.power() }
        case .on:
            await tv.turnOn()
            guard tv.state == .on else { break }
            if let input = moment.input { tv.setInput(input) }
            if let mode = moment.pictureMode, tv.canType { tv.setPictureMode(mode) }
            if let package = moment.appPackage {
                tv.open(TVApp(title: moment.appTitle ?? "the app", package: package, background: 0, foreground: 0))
            }
        }
        try? await Task.sleep(nanoseconds: 1_500_000_000)   // let the last messages leave before iOS pauses us
    }

    static func apply(_ moment: Moment, to bus: LightBus) {
        let room = bus.room
        bus.room = nil          // a moment sets every lamp in the place, whatever room is picked
        defer { bus.room = room }
        let parts = moment.lights.split(separator: ":", maxSplits: 1).map(String.init)
        let value = parts.count > 1 ? parts[1] : ""
        switch parts.first {
        case "off":
            bus.setAllPower(false)
        case "white":
            for lamp in bus.lights { bus.setLamp(lamp, level: moment.level, shade: .white(Int(value) ?? 2700)) }
        case "colour":
            for lamp in bus.lights { bus.setLamp(lamp, level: moment.level, shade: .colour(Double(value) ?? 225, 1)) }
        case "scene":
            if let scene = WizScene.find(Int(value) ?? 0) { bus.setScene(scene, level: moment.level) }
        case "saved":
            if let scene = bus.saved.first(where: { $0.name == value }) { bus.applySaved(scene) }
        default:
            break
        }
    }
}
