// TV Remote's Mac helper: lets the iPhone app's Mac tab move the pointer, click, drag, scroll and
// send shortcuts (copy, Mission Control, volume, ...) over your Wi-Fi.
//
// It listens on UDP port 47800 and shows itself on the network as "_tvmac._udp" so the app finds it.
// Each message starts with the 6-digit pairing code (in ~/Library/Application Support/TVRemoteMac/code);
// anything without it is ignored, so other people on the same Wi-Fi can't use it.
// Needs: System Settings → Privacy & Security → System & App Protection Override (Accessibility before
// macOS 27.3) → allow "TV Remote Helper".
//
// Build: swiftc -O TVRemoteMac.swift -o tvremote-mac   (mac/install.sh does this and starts it at login)

import AppKit
import ApplicationServices
import Foundation
import Network

let support = FileManager.default.homeDirectoryForCurrentUser
    .appendingPathComponent("Library/Application Support/TVRemoteMac")
try? FileManager.default.createDirectory(at: support, withIntermediateDirectories: true)
let codeFile = support.appendingPathComponent("code")

// The pairing code: made once, kept.
let code: String = {
    if let saved = try? String(contentsOf: codeFile, encoding: .utf8).trimmingCharacters(in: .whitespacesAndNewlines),
       saved.count == 6 { return saved }
    let fresh = String(format: "%06d", Int.random(in: 0...999_999))
    try? fresh.write(to: codeFile, atomically: true, encoding: .utf8)
    return fresh
}()

if CommandLine.arguments.contains("--code") {
    print(code)
    exit(0)
}

// Asks for Accessibility once (macOS shows its own prompt); events are dropped until it's allowed.
setvbuf(stdout, nil, _IOLBF, 0)
let trusted = AXIsProcessTrustedWithOptions([kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary)
print("tvremote-mac: code \(code), accessibility \(trusted ? "allowed" : "NOT allowed yet")")

// MARK: Pointer

enum Pointer {
    static var dragging = false
    static var lastClick = Date.distantPast
    static var clicks = 0
    static let source = CGEventSource(stateID: .hidSystemState)

    // Shift, Control, Option and Command as held on a real keyboard now (not ones this helper sent).
    static var held: CGEventFlags {
        let real = CGEventSource.flagsState(.hidSystemState)
        return real.intersection([.maskShift, .maskControl, .maskAlternate, .maskCommand])
            .subtracting(Keys.recentlySent ? [.maskShift, .maskControl, .maskAlternate, .maskCommand] : [])
    }

    static var location: CGPoint { CGEvent(source: nil)?.location ?? .zero }

    // Keeps the pointer on a screen (screens can be side by side, any size).
    static func clamp(_ p: CGPoint) -> CGPoint {
        var count: UInt32 = 0
        CGGetActiveDisplayList(0, nil, &count)
        var ids = [CGDirectDisplayID](repeating: 0, count: Int(count))
        CGGetActiveDisplayList(count, &ids, &count)
        let screens = ids.map { CGDisplayBounds($0) }
        if screens.contains(where: { $0.contains(p) }) { return p }
        // Nearest point on the nearest screen.
        var best = p, bestDistance = CGFloat.infinity
        for s in screens {
            let q = CGPoint(x: min(max(p.x, s.minX), s.maxX - 1), y: min(max(p.y, s.minY), s.maxY - 1))
            let d = hypot(q.x - p.x, q.y - p.y)
            if d < bestDistance { best = q; bestDistance = d }
        }
        return best
    }

    static func move(_ dx: Double, _ dy: Double) {
        let to = clamp(CGPoint(x: location.x + dx, y: location.y + dy))
        let type: CGEventType = dragging ? .leftMouseDragged : .mouseMoved
        let event = CGEvent(mouseEventSource: source, mouseType: type, mouseCursorPosition: to, mouseButton: .left)
        event?.flags = held
        event?.setIntegerValueField(.mouseEventDeltaX, value: Int64(dx))
        event?.setIntegerValueField(.mouseEventDeltaY, value: Int64(dy))
        event?.post(tap: .cghidEventTap)
    }

    static func button(_ type: CGEventType, _ button: CGMouseButton, count: Int = 1) {
        let event = CGEvent(mouseEventSource: source, mouseType: type, mouseCursorPosition: location, mouseButton: button)
        // Only the keys really held on the Mac's keyboard: a Control left over from a shortcut sent here
        // would make a click a right-click (Control-click).
        event?.flags = held
        event?.setIntegerValueField(.mouseEventClickState, value: Int64(count))
        event?.post(tap: .cghidEventTap)
    }

    // Taps close together count as a double (or triple) click, as with a real trackpad.
    static func click() {
        clicks = Date().timeIntervalSince(lastClick) < NSEvent.doubleClickInterval ? min(clicks + 1, 3) : 1
        lastClick = Date()
        button(.leftMouseDown, .left, count: clicks)
        button(.leftMouseUp, .left, count: clicks)
    }

    static func rightClick() {
        button(.rightMouseDown, .right)
        button(.rightMouseUp, .right)
    }

    static func down() { dragging = true; button(.leftMouseDown, .left) }
    static func up() { dragging = false; button(.leftMouseUp, .left) }

    // Scrolling as a trackpad sends it: continuous pixels with a phase (began, changed, ended) and, after
    // the fingers lift, momentum (begin, continue, end). Apps use these for rubber-banding at the edges
    // and two-finger swipes back and forward. The direction (natural or not) is the iPhone's job.
    //   phase: 0 none, 1 began, 2 changed, 4 ended, 8 cancelled, 128 may begin
    //   momentum: 0 none, 1 begin, 2 continue, 3 end
    static var rest = (x: 0.0, y: 0.0)
    static func scroll(_ dx: Double, _ dy: Double, phase: Int64 = 0, momentum: Int64 = 0) {
        let x = dx + rest.x, y = dy + rest.y
        let ix = x.rounded(.towardZero), iy = y.rounded(.towardZero)
        rest = (x - ix, y - iy)
        guard let event = CGEvent(scrollWheelEvent2Source: source, units: .pixel, wheelCount: 2,
                                  wheel1: Int32(iy), wheel2: Int32(ix), wheel3: 0) else { return }
        event.setIntegerValueField(.scrollWheelEventIsContinuous, value: 1)
        event.setDoubleValueField(.scrollWheelEventFixedPtDeltaAxis1, value: y)
        event.setDoubleValueField(.scrollWheelEventFixedPtDeltaAxis2, value: x)
        event.setIntegerValueField(.scrollWheelEventPointDeltaAxis1, value: Int64(iy))
        event.setIntegerValueField(.scrollWheelEventPointDeltaAxis2, value: Int64(ix))
        event.setIntegerValueField(.scrollWheelEventScrollPhase, value: phase)
        event.setIntegerValueField(.scrollWheelEventMomentumPhase, value: momentum)
        event.post(tap: .cghidEventTap)
        if phase == 4 || phase == 8 || momentum == 3 { rest = (0, 0) }
    }
}

// MARK: Keys

enum Keys {
    // Shortcuts use their own event source, so their modifiers never leak into clicks.
    static let source = CGEventSource(stateID: .privateState)
    static var lastSent = Date.distantPast
    static var recentlySent: Bool { Date().timeIntervalSince(lastSent) < 1 }

    static func press(_ key: CGKeyCode, _ flags: CGEventFlags = []) {
        lastSent = Date()
        for down in [true, false] {
            let event = CGEvent(keyboardEventSource: source, virtualKey: key, keyDown: down)
            event?.flags = flags
            event?.post(tap: .cghidEventTap)
        }
    }

    // Volume, play/pause and brightness keys (the "system defined" events the top row sends).
    static func media(_ key: Int32) {
        for down in [true, false] {
            let flags = NSEvent.ModifierFlags(rawValue: down ? 0xA00 : 0xB00)
            let data1 = Int((key << 16) | ((down ? 0xA : 0xB) << 8))
            NSEvent.otherEvent(with: .systemDefined, location: .zero, modifierFlags: flags, timestamp: 0,
                               windowNumber: 0, context: nil, subtype: 8, data1: data1, data2: -1)?
                .cgEvent?.post(tap: .cghidEventTap)
        }
    }

    static func shell(_ path: String, _ args: [String]) {
        let task = Process()
        task.executableURL = URL(fileURLWithPath: path)
        task.arguments = args
        try? task.run()
    }

    // A character with modifiers held (sticky ⌘ ⌥ ⌃ ⇧ on the iPhone): its key on a US layout, then the flags.
    static let codes: [Character: CGKeyCode] = [
        "a": 0, "s": 1, "d": 2, "f": 3, "h": 4, "g": 5, "z": 6, "x": 7, "c": 8, "v": 9, "b": 11, "q": 12, "w": 13,
        "e": 14, "r": 15, "y": 16, "t": 17, "1": 18, "2": 19, "3": 20, "4": 21, "6": 22, "5": 23, "=": 24, "9": 25,
        "7": 26, "-": 27, "8": 28, "0": 29, "]": 30, "o": 31, "u": 32, "[": 33, "i": 34, "p": 35, "l": 37, "j": 38,
        "'": 39, "k": 40, ";": 41, "\\": 42, ",": 43, "/": 44, "n": 45, "m": 46, ".": 47, " ": 49, "`": 50,
    ]
    static func chord(_ flags: UInt64, _ text: String) {
        for ch in text.lowercased() {
            guard let code = codes[ch] else { continue }
            press(code, CGEventFlags(rawValue: flags))
        }
    }

    static func open(_ app: String, _ args: [String] = []) {
        let task = Process()
        task.executableURL = URL(fileURLWithPath: "/usr/bin/open")
        task.arguments = ["-a", app] + (args.isEmpty ? [] : ["--args"] + args)
        try? task.run()
    }

    // Typed text, any language: sent as Unicode, not key codes.
    static func type(_ text: String) {
        for ch in text {
            if ch == "\n" { press(36); continue }
            let units = Array(String(ch).utf16)
            for down in [true, false] {
                let event = CGEvent(keyboardEventSource: source, virtualKey: 0, keyDown: down)
                event?.keyboardSetUnicodeString(stringLength: units.count, unicodeString: units)
                event?.post(tap: .cghidEventTap)
            }
        }
    }

    static func run(_ name: String) {
        let cmd = CGEventFlags.maskCommand, shift = CGEventFlags.maskShift, ctrl = CGEventFlags.maskControl
        switch name {
        case "copy": press(8, cmd)
        case "cut": press(7, cmd)
        case "paste": press(9, cmd)
        case "undo": press(6, cmd)
        case "redo": press(6, [cmd, shift])
        case "all": press(0, cmd)
        case "find": press(3, cmd)
        case "save": press(1, cmd)
        case "newtab": press(17, cmd)
        case "closetab": press(13, cmd)
        case "quit": press(12, cmd)
        case "switch": press(48, cmd)                 // ⌘Tab: back to the last app
        case "spotlight": press(49, cmd)
        case "screenshot": press(21, [cmd, shift])    // ⌘⇧4: pick an area
        case "lock": press(12, [cmd, ctrl])
        case "sleep": shell("/usr/bin/pmset", ["sleepnow"])
        case "displayoff": shell("/usr/bin/pmset", ["displaysleepnow"])
        case "f11": press(103)
        case "pageup": press(116)
        case "pagedown": press(121)
        case "home": press(115)
        case "end": press(119)
        case "missioncontrol": open("Mission Control")
        case "appwindows": open("Mission Control", ["2"])
        case "desktop": open("Mission Control", ["1"])
        case "spaceleft": press(123, ctrl)
        case "spaceright": press(124, ctrl)
        case "back": press(33, cmd)                   // ⌘[
        case "forward": press(30, cmd)                // ⌘]
        case "zoomin": press(24, cmd)                 // ⌘=
        case "zoomout": press(27, cmd)                // ⌘-
        case "esc": press(53)
        case "return": press(36)
        case "delete": press(51)
        case "tab": press(48)
        case "space": press(49)
        case "left": press(123)
        case "right": press(124)
        case "down": press(125)
        case "up": press(126)
        case "fullscreen": press(3, [cmd, ctrl])
        case "volup": media(0)
        case "voldown": media(1)
        case "mute": media(7)
        case "play": media(16)
        case "next": media(17)
        case "previous": media(18)
        case "brightup": media(2)
        case "brightdown": media(3)
        case "lookup": press(2, [cmd, ctrl])          // ⌃⌘D, as a three-finger tap does
        case "launchpad":                             // "Apps" from macOS 26, Launchpad before
            if FileManager.default.fileExists(atPath: "/System/Applications/Apps.app") { open("Apps") } else { open("Launchpad") }
        default: break
        }
    }
}

// MARK: Your trackpad settings (System Settings → Trackpad), so the iPhone behaves the same

func trackpadSettings() -> String {
    let global = UserDefaults.standard
    let pad = UserDefaults(suiteName: "com.apple.AppleMultitouchTrackpad")
    let dock = UserDefaults(suiteName: "com.apple.dock")
    func int(_ key: String, _ fallback: Int) -> Int { (pad?.object(forKey: key) as? Int) ?? fallback }
    let speed = (global.object(forKey: "com.apple.trackpad.scaling") as? Double) ?? 1.0
    let natural = (global.object(forKey: "com.apple.swipescrolldirection") as? Bool) ?? true
    let pages = (global.object(forKey: "AppleEnableSwipeNavigateWithScrolls") as? Bool) ?? true
    let expose = (dock?.object(forKey: "showAppExposeGestureEnabled") as? Bool) ?? false
    let values: [(String, String)] = [
        ("speed", String(format: "%.3f", speed)),
        ("natural", natural ? "1" : "0"),
        ("pages2", pages ? "1" : "0"),                                  // two-finger swipe between pages
        ("tap", "\(int("Clicking", 0))"),
        ("right", "\(int("TrackpadRightClick", 1))"),
        ("drag3", "\(int("TrackpadThreeFingerDrag", 0))"),
        ("h3", "\(int("TrackpadThreeFingerHorizSwipeGesture", 2))"),      // 0 off, 1 pages, 2 desktops
        ("v3", "\(int("TrackpadThreeFingerVertSwipeGesture", 2))"),       // 2: Mission Control / App Exposé
        ("h4", "\(int("TrackpadFourFingerHorizSwipeGesture", 2))"),
        ("v4", "\(int("TrackpadFourFingerVertSwipeGesture", 2))"),
        ("expose", expose ? "1" : "0"),
        ("pinch", "\(int("TrackpadPinch", 1))"),
        ("tap3", "\(int("TrackpadThreeFingerTapGesture", 0))"),           // 2: look up
        ("pinch4", "\(int("TrackpadFourFingerPinchGesture", 2))"),        // Launchpad / show desktop
    ]
    return values.map { "\($0.0)=\($0.1)" }.joined(separator: " ")
}

// MARK: Apps and what's playing (answers to the iPhone)

// The apps in the Dock that are open: "bundle id <tab> name <tab> 1 if it's in front", one per line.
func runningApps() -> String {
    NSWorkspace.shared.runningApplications
        .filter { $0.activationPolicy == .regular }
        .compactMap { app in
            app.bundleIdentifier.map { "\($0)\t\(app.localizedName ?? $0)\t\(app.isActive ? 1 : 0)" }
        }
        .joined(separator: "\n")
}

// An open app's icon as a PNG in base64, as large as fits in one packet (macOS caps one at 9 KB).
func appIcon(_ bundle: String) -> String? {
    guard let icon = NSRunningApplication.runningApplications(withBundleIdentifier: bundle).first?.icon else { return nil }
    for pixels in [64, 52, 40, 32] {
        let size = NSSize(width: pixels / 2, height: pixels / 2)
        guard let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: pixels, pixelsHigh: pixels, bitsPerSample: 8,
                                         samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
                                         bytesPerRow: 0, bitsPerPixel: 0) else { return nil }
        rep.size = size
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
        icon.draw(in: NSRect(origin: .zero, size: size))
        NSGraphicsContext.restoreGraphicsState()
        if let text = rep.representation(using: .png, properties: [:])?.base64EncodedString(), text.count < 8_800 {
            return text
        }
    }
    return nil
}

func activate(_ bundle: String) {
    NSRunningApplication.runningApplications(withBundleIdentifier: bundle).first?.activate(options: [.activateAllWindows])
}

// The Mac's sound: "level muted" (0-100, 0/1). Standard additions: no permission needed.
func volumeState() -> String {
    var error: NSDictionary?
    let script = "set v to get volume settings\nreturn ((output volume of v) as string) & \" \" & ((output muted of v) as string)"
    let text = NSAppleScript(source: script)?.executeAndReturnError(&error).stringValue ?? ""
    let parts = text.split(separator: " ")
    guard parts.count == 2 else { return "" }
    return "\(parts[0]) \(parts[1] == "true" ? 1 : 0)"
}

func setVolume(_ level: Int) {
    var error: NSDictionary?
    NSAppleScript(source: "set volume output volume \(max(0, min(100, level))) without output muted")?.executeAndReturnError(&error)
}

func quitApp(_ bundle: String, force: Bool) {
    guard let app = NSRunningApplication.runningApplications(withBundleIdentifier: bundle).first else { return }
    _ = force ? app.forceTerminate() : app.terminate()
}

func hideApp(_ bundle: String) {
    NSRunningApplication.runningApplications(withBundleIdentifier: bundle).first?.hide()
}

// What Spotify or Music is playing: "app <tab> title <tab> artist <tab> playing|paused", or empty.
// macOS asks once on the Mac whether TV Remote Helper may read each of them.
func nowPlaying() -> String {
    let running = Set(NSWorkspace.shared.runningApplications.compactMap(\.bundleIdentifier))
    for (bundle, name) in [("com.spotify.client", "Spotify"), ("com.apple.Music", "Music")] where running.contains(bundle) {
        let source = """
        tell application "\(name)"
            if player state is stopped then return ""
            set t to current track
            return "\(name)" & tab & (name of t) & tab & (artist of t) & tab & (player state as string)
        end tell
        """
        var error: NSDictionary?
        if let text = NSAppleScript(source: source)?.executeAndReturnError(&error).stringValue, !text.isEmpty {
            return text
        }
    }
    return ""
}

// MARK: Network

// One message per packet: "<code> <command> [values]".
func handle(_ text: String) -> Bool {
    let parts = text.split(separator: " ", maxSplits: 2, omittingEmptySubsequences: true).map(String.init)
    guard parts.count >= 2, parts[0] == code else { return false }
    let rest = parts.count > 2 ? parts[2] : ""
    let numbers = rest.split(separator: " ").compactMap { Double($0) }
    switch parts[1] {
    case "hi": break
    case "m" where numbers.count == 2: Pointer.move(numbers[0], numbers[1])
    case "s" where numbers.count >= 2:
        Pointer.scroll(numbers[0], numbers[1], phase: numbers.count > 2 ? Int64(numbers[2]) : 0,
                       momentum: numbers.count > 3 ? Int64(numbers[3]) : 0)
    // Any key with modifiers: "kc <key code> <flags>" (flags as CGEventFlags' raw value), so new
    // shortcuts need only an iPhone update.
    case "kc" where numbers.count >= 1:
        Keys.press(CGKeyCode(numbers[0]), CGEventFlags(rawValue: numbers.count > 1 ? UInt64(numbers[1]) : 0))
    case "mk" where numbers.count == 1: Keys.media(Int32(numbers[0]))
    case "c": Pointer.click()
    case "r": Pointer.rightClick()
    case "d": Pointer.down()
    case "u": Pointer.up()
    case "k": Keys.run(rest)
    case "t": Keys.type(rest.removingPercentEncoding ?? rest)
    case "km":   // "km <flags> <text>": letters with modifiers held
        let bits = rest.split(separator: " ", maxSplits: 1).map(String.init)
        if bits.count == 2, let flags = UInt64(bits[0]) { Keys.chord(flags, bits[1].removingPercentEncoding ?? bits[1]) }
    case "open": activate(rest)
    case "quit": quitApp(rest, force: false)
    case "forcequit": quitApp(rest, force: true)
    case "hide": hideApp(rest)
    case "setvol" where numbers.count == 1: setVolume(Int(numbers[0]))
    case "clip":   // "clip <text, percent-encoded>": put it on the Mac's clipboard
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(rest.removingPercentEncoding ?? rest, forType: .string)
    default: break
    }
    return true
}

let parameters = NWParameters.udp
parameters.allowLocalEndpointReuse = true
guard let listener = try? NWListener(using: parameters, on: 47800) else {
    print("tvremote-mac: port 47800 is in use (is it already running?)")
    exit(1)
}
listener.service = NWListener.Service(name: Host.current().localizedName ?? "Mac", type: "_tvmac._udp")
listener.newConnectionHandler = { connection in
    connection.start(queue: .main)
    func receive() {
        connection.receiveMessage { data, _, _, error in
            if let data, let text = String(data: data, encoding: .utf8) {
                let ok = handle(text)
                // Answers a correct "hi", so the app can show it's connected (or that the code is wrong, or that macOS hasn't allowed it yet).
                let words = text.split(separator: " ", maxSplits: 2).map(String.init)
                var answer: String?
                switch words.dropFirst().first {
                case "hi": answer = ok ? (AXIsProcessTrusted() ? "ok " : "noaccess ") + trackpadSettings() : "badcode"
                case "apps" where ok: answer = "apps\n" + runningApps()
                case "icon" where ok && words.count > 2: answer = appIcon(words[2]).map { "icon \(words[2]) \($0)" }
                case "np" where ok: answer = "np\t" + nowPlaying()
                case "vol" where ok: answer = "vol " + volumeState()
                case "getclip" where ok:
                    // As much as fits in one packet (macOS caps one at 9 KB).
                    var text = String((NSPasteboard.general.string(forType: .string) ?? "").prefix(3000))
                    var coded = text.addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? ""
                    while coded.count > 8_500 {
                        text = String(text.prefix(text.count * 3 / 4))
                        coded = text.addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? ""
                    }
                    answer = "clip " + coded
                default: break
                }
                if let answer { connection.send(content: Data(answer.utf8), completion: .idempotent) }
            }
            if error == nil { receive() } else { connection.cancel() }
        }
    }
    receive()
}
listener.stateUpdateHandler = { state in
    if case .failed(let error) = state { print("tvremote-mac: \(error)"); exit(1) }
}
listener.start(queue: .main)
dispatchMain()
