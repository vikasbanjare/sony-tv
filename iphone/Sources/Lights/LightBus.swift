import Darwin
import Foundation
import Network

// Smart lights on the home Wi-Fi, found and driven directly (no cloud, no brand apps):
//   Philips WiZ:  JSON over UDP port 38899 ("getPilot" to find, "setPilot" to set). Fast enough for
//                 live colour. In the WiZ app, Settings → Security → "Allow local communication" on.
//   Yeelight / Mi (Yeelight-made) lamps: JSON lines over TCP port 55443, after "LAN Control" is
//                 turned on in the Yeelight app. Live colour uses the lamp's "music mode": it connects
//                 back to the iPhone and then takes commands without its once-a-second limit.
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
    enum Kind: String, Codable { case wiz, yeelight }
    let kind: Kind
    let ip: String
    var name: String
    var on = true
    var follows: Follow? = nil  // nil: automatic (1st light the main colour, 2nd the next, ...)
    // From "Calibrate colours": turns the colour wanted (red, green, blue, linear) into what to send this
    // light's LEDs so it looks that colour (3 x 3, row by row). nil: not calibrated, a typical balance is used.
    var colourFix: [Double]? = nil
    var mac: String? = nil      // WiZ only: the same lamp even when the router gives it a new address
    // What it was last set to, by hand or by the shared controls: brightness 1-100, and either a white
    // (kelvin) or a colour (hue in degrees, saturation 0-1).
    var level: Int? = nil
    var kelvin: Int? = nil
    var hue: Double? = nil
    var saturation: Double? = nil
    var room: String? = nil     // "Living room", "Bedroom"... within the place
    var sceneId: Int? = nil     // showing one of the bulb's own scenes (WizScene), at this speed
    var speed: Int? = nil
    var id: String { kind.rawValue + "@" + ip }

    var brand: String {
        switch kind {
        case .wiz: return "Philips WiZ"
        case .yeelight: return "Mi / Yeelight"
        }
    }
}

@MainActor
final class LightBus: ObservableObject {
    @Published private(set) var lights: [Light] = []     // the lights of the place picked now
    @Published private(set) var places: [String] = ["Home"]
    @Published private(set) var place = "Home"
    @Published private(set) var scanning = false
    @Published private(set) var message: String?
    // Lamps still called by their serial ("WiZ light B05F"): each is blinked and named in turn (only lamps that answered the scan).
    @Published private(set) var toName: [Light] = []

    private let wiz = WizSocket()
    private var yeelights: [String: YeelightLink] = [:]
    private var lastLive = Date.distantPast
    private var byPlace: [String: [Light]] = [:]          // every place's lights, saved together

    init() {
        if let data = UserDefaults.standard.data(forKey: "placeLights"),
           let saved = try? JSONDecoder().decode([String: [Light]].self, from: data), !saved.isEmpty {
            byPlace = saved
            places = UserDefaults.standard.stringArray(forKey: "places")?.filter { saved[$0] != nil } ?? []
            for name in saved.keys.sorted() where !places.contains(name) { places.append(name) }
            let last = UserDefaults.standard.string(forKey: "place") ?? ""
            place = places.contains(last) ? last : places[0]
            lights = byPlace[place] ?? []
        } else if let data = UserDefaults.standard.data(forKey: "lights"),
           let list = (try? JSONSerialization.jsonObject(with: data)) as? [[String: Any]],
           let kept = try? JSONSerialization.data(withJSONObject: list.filter { ($0["kind"] as? String) != "mi" }),
           let saved = try? JSONDecoder().decode([Light].self, from: kept) {
            // Lights saved before places existed (Mi Home lights, no longer supported, are left out) become "Home".
            lights = saved
            save()
        }
        loadSaved()
    }

    // MARK: Places (home, a friend's flat, ...): each keeps its own lights.

    func pick(_ name: String) {
        guard places.contains(name), name != place else { return }
        stopLive()
        save()
        place = name
        lights = byPlace[name] ?? []
        room = nil
        message = nil
        save()
        loadSaved()
    }

    @discardableResult
    func addPlace(_ name: String? = nil) -> String {
        var title = name?.trimmingCharacters(in: .whitespaces) ?? ""
        if title.isEmpty { title = "Place \(places.count + 1)" }
        var unique = title, n = 2
        while places.contains(unique) { unique = "\(title) \(n)"; n += 1 }
        places.append(unique)
        byPlace[unique] = []
        pick(unique)
        return unique
    }

    func renamePlace(_ name: String) {
        let title = name.trimmingCharacters(in: .whitespaces)
        guard !title.isEmpty, title != place, !places.contains(title),
              let index = places.firstIndex(of: place) else { return }
        byPlace[title] = byPlace.removeValue(forKey: place) ?? lights
        if let data = UserDefaults.standard.data(forKey: "savedScenes." + place) {
            UserDefaults.standard.set(data, forKey: "savedScenes." + title)
        }
        places[index] = title
        place = title
        save()
    }

    // Removes the place picked now and its lights (the last place can't go).
    func removePlace() {
        guard places.count > 1, let index = places.firstIndex(of: place) else { return }
        byPlace[place] = nil
        places.remove(at: index)
        place = places[max(0, index - 1)]
        lights = byPlace[place] ?? []
        save()
        loadSaved()
    }

    // Looks at every address on this Wi-Fi for WiZ and Yeelight lights (a few seconds).
    // On a different Wi-Fi (say, at a friend's), when none of this place's lights answer: goes to the place
    // whose lights do, or starts a new place for the lights found there.
    func scan() async {
        guard !scanning else { return }
        scanning = true
        message = nil
        let hosts = LocalNet.hosts()
        guard !hosts.isEmpty else {
            scanning = false
            message = "Connect this iPhone to the Wi-Fi the lights are on, then scan again."
            return
        }
        async let wizFound = wiz.discover(hosts)
        async let yeeFound = YeelightLink.probe(hosts)
        let (wizzes, yeeProbe) = await (wizFound, yeeFound)
        let yees = yeeProbe.lights
        // Saved "lamps" that turned out to be some other device with the same port open: not lights, drop them.
        let notLights = Set(yeeProbe.notLights)
        if lights.contains(where: { $0.kind == .yeelight && notLights.contains($0.ip) }) {
            lights.removeAll { $0.kind == .yeelight && notLights.contains($0.ip) }
            save()
        }
        let found = wizzes.count + yees.count
        guard found > 0 else {
            scanning = false
            message = "No lights answered. Check they're on this Wi-Fi, and (WiZ) that local communication is allowed in the WiZ app."
            return
        }

        // Which saved lights answered, in each place.
        let macs = Set(wizzes.values.map { $0.lowercased() })
        let wizIPs = Set(wizzes.keys), yeeIPs = Set(yees)
        func answered(_ light: Light) -> Bool {
            switch light.kind {
            case .wiz: return light.mac.map { macs.contains($0) } ?? wizIPs.contains(light.ip)
            case .yeelight: return yeeIPs.contains(light.ip)
            }
        }
        save()
        var moved: String?
        if !lights.isEmpty, !lights.contains(where: answered) {
            if let other = places.first(where: { $0 != place && (byPlace[$0] ?? []).contains(where: answered) }) {
                pick(other)
                moved = "You're at \(other)."
            } else {
                let name = addPlace()
                moved = "New Wi-Fi: these lights are saved as \(name). Rename it from the menu under Lights."
            }
        }

        var all = lights
        var added = 0
        for (ip, mac) in wizzes {
            let id = mac.lowercased()
            if let index = all.firstIndex(where: { $0.kind == .wiz && ($0.mac == id || ($0.mac == nil && $0.ip == ip)) }) {
                let old = all[index]   // same lamp: keep its name and settings, take its address now
                var lamp = Light(kind: .wiz, ip: ip, name: old.name, on: old.on, follows: old.follows, colourFix: old.colourFix)
                lamp.mac = id
                lamp.level = old.level
                lamp.kelvin = old.kelvin
                lamp.hue = old.hue
                lamp.saturation = old.saturation
                lamp.room = old.room
                lamp.sceneId = old.sceneId
                lamp.speed = old.speed
                all[index] = lamp
            } else {
                var lamp = Light(kind: .wiz, ip: ip, name: "WiZ light " + String(mac.suffix(4)).uppercased())
                lamp.mac = id
                all.append(lamp)
                added += 1
            }
        }
        for ip in yees where !all.contains(where: { $0.kind == .yeelight && $0.ip == ip }) {
            all.append(Light(kind: .yeelight, ip: ip, name: "Mi light " + (ip.split(separator: ".").last.map(String.init) ?? "")))
            added += 1
        }
        lights = all.sorted { $0.name < $1.name }
        save()
        let asked = Set(UserDefaults.standard.stringArray(forKey: "lampsAsked") ?? [])
        toName = lights.filter { lamp in
            (lamp.name.hasPrefix("WiZ light ") || lamp.name.hasPrefix("Mi light ")) && !asked.contains(lamp.mac ?? lamp.id)
                && answered(lamp)
        }
        scanning = false
        message = moved ?? (added == 0 ? "All \(found) light\(found == 1 ? "" : "s") answered."
                                       : "Found \(added) new light\(added == 1 ? "" : "s").")
    }

    // Names the lamp being asked about (nil: skip it, and don't ask again), then blinks the next one.
    func nameNext(_ name: String?) {
        guard let lamp = toName.first else { return }
        if let name { rename(lamp, name) }
        var asked = UserDefaults.standard.stringArray(forKey: "lampsAsked") ?? []
        asked.append(lamp.mac ?? lamp.id)
        UserDefaults.standard.set(asked, forKey: "lampsAsked")
        toName.removeFirst()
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
        }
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
        let order = lights.filter(\.on).firstIndex(where: { $0.id == light.id }) ?? 0
        return [Follow.main1, .main2, .main3][order % 3]
    }

    // One sync update: each light gets the colour of the part of the picture it follows.
    func apply(_ scene: [Follow: TVColor]) {
        guard Date().timeIntervalSince(lastLive) >= 1.0 / 12 else { return }
        lastLive = Date()
        for light in lights where light.on {
            guard let reading = scene[follow(of: light)] ?? scene[.whole] else { continue }
            send(light, r: reading.r, g: reading.g, b: reading.b, brightness: reading.brightness, live: true, white: reading.white,
                 temp: 2700)
        }
    }

    func rename(_ light: Light, _ name: String) {
        let trimmed = name.trimmingCharacters(in: .whitespaces)
        guard !trimmed.isEmpty, let index = lights.firstIndex(where: { $0.id == light.id }) else { return }
        lights[index].name = trimmed
        save()
    }

    func setAllPower(_ on: Bool) {
        for light in lights where inRoom(light) { setPower(light, on) }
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
        for light in lights where light.on && inRoom(light) {
            send(light, r: r, g: g, b: b, brightness: brightness, live: live, white: white, temp: temp)
        }
        guard !live else { return }
        // Remember it on each lamp that's on, so its own controls start from here.
        let (h, sat) = LightColour.hueSaturation(r: r, g: g, b: b)
        for index in lights.indices where lights[index].on && inRoom(lights[index]) {
            lights[index].sceneId = nil
            lights[index].level = max(1, min(100, Int((brightness * 100).rounded())))
            if white { lights[index].kelvin = temp; lights[index].hue = nil; lights[index].saturation = nil }
            else { lights[index].kelvin = nil; lights[index].hue = h; lights[index].saturation = sat }
        }
        save()
    }

    // MARK: One lamp by hand

    enum Shade: Equatable {
        case white(Int)                 // kelvin, 2200 (candle) to 6500 (cool daylight)
        case colour(Double, Double)     // hue in degrees, saturation 0-1
    }

    // Sets one lamp's brightness (1-100) and colour, and turns it on. "live" while a finger is dragging:
    // sent quickly and not saved yet.
    func setLamp(_ light: Light, level: Int, shade: Shade, live: Bool = false) {
        guard let index = lights.firstIndex(where: { $0.id == light.id }) else { return }
        let level = max(1, min(100, level))
        if !lights[index].on {
            lights[index].on = true
            sendPower(lights[index], true)
        }
        lights[index].level = level
        lights[index].sceneId = nil
        switch shade {
        case .white(let k):
            lights[index].kelvin = k; lights[index].hue = nil; lights[index].saturation = nil
            send(lights[index], r: 1, g: 1, b: 1, brightness: Double(level) / 100, live: live, white: true, temp: k)
        case .colour(let h, let sat):
            lights[index].kelvin = nil; lights[index].hue = h; lights[index].saturation = sat
            let (r, g, b) = LightColour.rgb(hue: h, saturation: sat)
            send(lights[index], r: r, g: g, b: b, brightness: Double(level) / 100, live: live, white: false)
        }
        if !live { save() }
    }

    // The colour a lamp was last set to, for drawing it.
    func shade(of light: Light) -> Shade {
        if let h = light.hue, let sat = light.saturation { return .colour(h, sat) }
        return .white(light.kelvin ?? 2700)
    }

    private func send(_ light: Light, r: Double, g: Double, b: Double, brightness: Double, live: Bool, white: Bool,
                      temp: Int = 5000) {
        let dim = max(10, min(100, Int((brightness * 100).rounded())))
        let drive = LightColour.drive(r: r, g: g, b: b, fix: light.colourFix, kind: light.kind)
        switch light.kind {
        case .wiz:
            // WiZ bulbs only show a colour properly from two of the red/green/blue LEDs (the WiZ app never
            // lights all three); paler colours come from adding the warm white LED, as the WiZ app does.
            let pilot: String
            if white || drive.saturation < 0.06 {
                pilot = #"{"method":"setPilot","params":{"state":true,"temp":\#(temp),"dimming":\#(dim)}}"#
            } else {
                let rgb = drive.rgb.map { Int(($0 * 255).rounded()) }
                pilot = #"{"method":"setPilot","params":{"state":true,"r":\#(rgb[0]),"g":\#(rgb[1]),"b":\#(rgb[2]),"c":0,"w":\#(drive.warm),"dimming":\#(dim)}}"#
            }
            wiz.send(pilot, to: light.ip)
        case .yeelight:
            // Yeelight takes hue and saturation directly, which keeps its colours true.
            let params: [Any] = white || drive.saturation < 0.06
                ? ["ct", temp, max(1, dim)]
                : ["hsv", Int(drive.hue.rounded()) % 360, Int((drive.saturation * 100).rounded()), max(1, dim)]
            yeelight(light.ip).command("set_scene", params, live: live)
        }
    }

    // MARK: Colour calibration (raw LED colours, bypassing the corrections above)

    enum Probe { case off, white, red, green, blue }

    func probe(_ light: Light, _ probe: Probe) {
        switch light.kind {
        case .wiz:
            let json: String
            switch probe {
            case .off: json = #"{"method":"setPilot","params":{"state":false}}"#
            case .white: json = #"{"method":"setPilot","params":{"state":true,"temp":4000,"dimming":100}}"#
            case .red: json = #"{"method":"setPilot","params":{"state":true,"r":255,"g":0,"b":0,"c":0,"w":0,"dimming":100}}"#
            case .green: json = #"{"method":"setPilot","params":{"state":true,"r":0,"g":255,"b":0,"c":0,"w":0,"dimming":100}}"#
            case .blue: json = #"{"method":"setPilot","params":{"state":true,"r":0,"g":0,"b":255,"c":0,"w":0,"dimming":100}}"#
            }
            wiz.send(json, to: light.ip)
        case .yeelight:
            let link = yeelight(light.ip)
            switch probe {
            case .off: link.command("set_power", ["off", "sudden", 0])
            case .white: link.command("set_scene", ["ct", 4000, 100])
            case .red: link.command("set_scene", ["color", 0xFF0000, 100])
            case .green: link.command("set_scene", ["color", 0x00FF00, 100])
            case .blue: link.command("set_scene", ["color", 0x0000FF, 100])
            }
        }
    }

    func setColourFix(_ light: Light, _ fix: [Double]?) {
        guard let index = lights.firstIndex(where: { $0.id == light.id }) else { return }
        lights[index].colourFix = fix
        save()
    }

    // Shows one colour on one light, through the corrections (to check a calibration).
    func show(_ light: Light, r: Double, g: Double, b: Double) {
        guard let current = lights.first(where: { $0.id == light.id }) else { return }
        send(current, r: r, g: g, b: b, brightness: 1, live: false, white: false)
    }

    // Live sync: Yeelight lamps switch to music mode so they can keep up.
    func startLive() {
        guard let me = LocalNet.wifiAddress()?.ip else { return }
        for light in lights where light.kind == .yeelight && light.on { yeelight(light.ip).startMusic(localIP: me) }
    }

    func stopLive() {
        for link in yeelights.values { link.stopMusic() }
    }

    private func yeelight(_ ip: String) -> YeelightLink {
        if let link = yeelights[ip] { return link }
        let link = YeelightLink(ip: ip)
        yeelights[ip] = link
        return link
    }

    // MARK: Rooms within the place. The shared controls and scenes act on the room picked (nil: every lamp).

    @Published var room: String?
    var rooms: [String] { Array(Set(lights.compactMap(\.room))).sorted() }
    var inScope: [Light] { lights.filter(inRoom) }
    func inRoom(_ light: Light) -> Bool { room == nil || light.room == room }

    func setRoom(_ light: Light, _ name: String?) {
        guard let index = lights.firstIndex(where: { $0.id == light.id }) else { return }
        let trimmed = name?.trimmingCharacters(in: .whitespaces)
        lights[index].room = trimmed?.isEmpty == false ? trimmed : nil
        if let room, !rooms.contains(room) { self.room = nil }
        save()
    }

    // MARK: The bulbs' own scenes

    func setScene(_ scene: WizScene, speed: Int = 100, level: Int) {
        for index in lights.indices where inRoom(lights[index]) {
            lights[index].on = true
            lights[index].sceneId = scene.id
            lights[index].speed = speed
            lights[index].level = max(10, min(100, level))
            sendScene(lights[index])
        }
        save()
    }

    // The speed of the scenes showing in the room picked (10 slow - 200 fast).
    func setSpeed(_ speed: Int) {
        for index in lights.indices where inRoom(lights[index]) && lights[index].on && lights[index].sceneId != nil {
            lights[index].speed = speed
            sendScene(lights[index])
        }
        save()
    }

    private func sendScene(_ light: Light) {
        guard let id = light.sceneId, let scene = WizScene.find(id) else { return }
        let dim = max(10, min(100, light.level ?? 80))
        switch light.kind {
        case .wiz:
            wiz.send(#"{"method":"setPilot","params":{"state":true,"sceneId":\#(id),"speed":\#(light.speed ?? 100),"dimming":\#(dim)}}"#,
                     to: light.ip)
        case .yeelight:
            sendPower(light, true)
            let (r, g, b) = scene.rgb
            send(light, r: r, g: g, b: b, brightness: Double(dim) / 100, live: false, white: false)
        }
    }

    // MARK: Scenes you save (per place)

    @Published private(set) var saved: [SavedScene] = []
    private var savedKey: String { "savedScenes." + place }

    private func loadSaved() {
        saved = UserDefaults.standard.data(forKey: savedKey)
            .flatMap { try? JSONDecoder().decode([SavedScene].self, from: $0) } ?? []
    }

    private func storeSaved() {
        if let data = try? JSONEncoder().encode(saved) { UserDefaults.standard.set(data, forKey: savedKey) }
    }

    // Saves how the lamps in the room picked are set now, under that name (replacing one with the same name).
    func saveScene(_ name: String) {
        let title = name.trimmingCharacters(in: .whitespaces)
        guard !title.isEmpty else { return }
        let shots = inScope.map { lamp in
            LampShot(key: lamp.mac ?? lamp.id, on: lamp.on, level: lamp.level ?? 80, kelvin: lamp.kelvin, hue: lamp.hue,
                     saturation: lamp.saturation, sceneId: lamp.sceneId, speed: lamp.speed)
        }
        saved.removeAll { $0.name == title }
        saved.append(SavedScene(name: title, lamps: shots))
        storeSaved()
    }

    func deleteScene(_ name: String) {
        saved.removeAll { $0.name == name }
        storeSaved()
    }

    func applySaved(_ scene: SavedScene) {
        for shot in scene.lamps {
            guard let index = lights.firstIndex(where: { ($0.mac ?? $0.id) == shot.key }) else { continue }
            let lamp = lights[index]
            if !shot.on { setPower(lamp, false); continue }
            if let id = shot.sceneId {
                lights[index].on = true
                lights[index].sceneId = id
                lights[index].speed = shot.speed
                lights[index].level = shot.level
                sendScene(lights[index])
            } else if let h = shot.hue, let sat = shot.saturation {
                setLamp(lamp, level: shot.level, shade: .colour(h, sat))
            } else {
                setLamp(lamp, level: shot.level, shade: .white(shot.kelvin ?? 2700))
            }
        }
        save()
    }

    private func save() {
        byPlace[place] = lights
        if let data = try? JSONEncoder().encode(byPlace) { UserDefaults.standard.set(data, forKey: "placeLights") }
        UserDefaults.standard.set(places, forKey: "places")
        UserDefaults.standard.set(place, forKey: "place")
    }
}

// MARK: - From a colour to what the LEDs get

enum LightColour {
    // Hue (degrees) and saturation (0-1) to red, green, blue at full brightness.
    static func rgb(hue: Double, saturation: Double) -> (Double, Double, Double) {
        let h = (hue.truncatingRemainder(dividingBy: 360) + 360).truncatingRemainder(dividingBy: 360) / 60
        let c = saturation, x = c * (1 - abs(h.truncatingRemainder(dividingBy: 2) - 1)), m = 1 - c
        let (r, g, b): (Double, Double, Double)
        switch h {
        case ..<1: (r, g, b) = (c, x, 0)
        case ..<2: (r, g, b) = (x, c, 0)
        case ..<3: (r, g, b) = (0, c, x)
        case ..<4: (r, g, b) = (0, x, c)
        case ..<5: (r, g, b) = (x, 0, c)
        default: (r, g, b) = (c, 0, x)
        }
        return (r + m, g + m, b + m)
    }

    static func hueSaturation(r: Double, g: Double, b: Double) -> (Double, Double) {
        let top = max(r, g, b), low = min(r, g, b), span = top - low
        guard top > 0, span > 0 else { return (0, 0) }
        var h: Double
        if top == r { h = (g - b) / span } else if top == g { h = 2 + (b - r) / span } else { h = 4 + (r - g) / span }
        h *= 60
        if h < 0 { h += 360 }
        return (h, span / top)
    }

    struct Drive {
        var rgb: [Double]       // 0-1, the colour LEDs, at most two lit
        var warm: Int           // 0-255, the warm white LED (WiZ), for paler colours
        var hue: Double         // degrees, of the colour as the light should show it
        var saturation: Double  // 0-1
    }

    // Without a calibration: a typical colour bulb's green LED is much brighter than its red and blue,
    // so equal values look green-yellow-ish. These tone it down (measured per light by "Calibrate colours").
    static func typical(_ kind: Light.Kind) -> [Double] {
        switch kind {
        case .wiz: return [1, 0, 0, 0, 0.72, 0, 0, 0, 1]
        case .yeelight: return [1, 0, 0, 0, 1, 0, 0, 0, 1]
        }
    }

    // r, g, b: the colour wanted (0-1, linear). Splits it into a pure colour and how much white is mixed in,
    // corrects the pure colour for this light's LEDs, and keeps it to two colour LEDs.
    static func drive(r: Double, g: Double, b: Double, fix: [Double]?, kind: Light.Kind) -> Drive {
        let high = max(r, g, b), low = min(r, g, b)
        guard high > 0.0001, high - low > 0.0001 else { return Drive(rgb: [0, 0, 0], warm: 0, hue: 0, saturation: 0) }
        let saturation = (high - low) / high
        let pure = [(r - low) / (high - low), (g - low) / (high - low), (b - low) / (high - low)]
        let hue = ColorSampler.hsv(pure[0], pure[1], pure[2]).0 * 360
        let m = fix ?? typical(kind)
        var led = (0..<3).map { row in max(0, m[row * 3] * pure[0] + m[row * 3 + 1] * pure[1] + m[row * 3 + 2] * pure[2]) }
        let least = led.min() ?? 0
        led = led.map { $0 - least }                        // two LEDs at most
        let top = led.max() ?? 0
        guard top > 0.0001 else { return Drive(rgb: [0, 0, 0], warm: 0, hue: hue, saturation: 0) }
        led = led.map { $0 / top }
        let shown = ColorSampler.hsv(led[0], led[1], led[2]).0 * 360
        // Like the WiZ app: from full colour down to half saturation the white LED fades in;
        // below half, the white is full and the colour fades out.
        var warm = 0.0
        if saturation >= 0.5 {
            warm = 1 - (saturation - 0.5) * 2
        } else {
            warm = 1
            led = led.map { $0 * saturation * 2 }
        }
        return Drive(rgb: led, warm: Int((warm * 128).rounded()), hue: shown, saturation: saturation)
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

    // A Yeelight answers on TCP 55443 once LAN Control is on. Every address is tried at once. A device that
    // only has the port open isn't enough: it has to answer a get_prop with a Yeelight reply. Those that
    // have the port open but answer something else are returned as "not lights", so a saved one is dropped.
    nonisolated static func discover(_ hosts: [String]) async -> [String] {
        await probe(hosts).lights
    }

    nonisolated static func probe(_ hosts: [String]) async -> (lights: [String], notLights: [String]) {
        await withTaskGroup(of: (String, Bool?).self) { group in
            for ip in hosts { group.addTask { (ip, await answers(ip)) } }
            var lights: [String] = [], others: [String] = []
            for await (ip, result) in group {
                if result == true { lights.append(ip) } else if result == false { others.append(ip) }
            }
            return (lights, others)
        }
    }

    // true: a Yeelight; false: something else has the port open; nil: nothing there.
    nonisolated private static func answers(_ ip: String) async -> Bool? {
        await withCheckedContinuation { (continuation: CheckedContinuation<Bool?, Never>) in
            let tcp = NWProtocolTCP.Options()
            tcp.connectionTimeout = 2
            let probe = NWConnection(host: NWEndpoint.Host(ip), port: 55443, using: NWParameters(tls: nil, tcp: tcp))
            let once = Once()
            func finish(_ value: Bool?) { if once.take() { probe.cancel(); continuation.resume(returning: value) } }
            probe.stateUpdateHandler = { state in
                switch state {
                case .ready:
                    let ask = #"{"id":1,"method":"get_prop","params":["power"]}"# + "\r\n"
                    probe.send(content: Data(ask.utf8), completion: .contentProcessed { _ in })
                    probe.receive(minimumIncompleteLength: 1, maximumLength: 2048) { data, _, _, _ in
                        let text = data.map { String(decoding: $0, as: UTF8.self) } ?? ""
                        finish(text.contains("\"result\"") || text.contains("\"error\"") && text.contains("\"id\""))
                    }
                case .failed, .waiting:
                    finish(nil)
                default:
                    break
                }
            }
            probe.start(queue: .global())
            DispatchQueue.global().asyncAfter(deadline: .now() + 3) { finish(nil) }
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
