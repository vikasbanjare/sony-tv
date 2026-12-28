import AppIntents
import Foundation

// Quick actions that work without opening the app: from the Lock Screen and Control Center (as
// controls), Siri, the Action Button and the Shortcuts app. Each one connects to the TV, sends its
// button and finishes, using the TV address saved in the app.
@MainActor
enum QuickTV {
    private static let ssip = SimpleIP()
    private static let helper = TVHelper()

    private static var host: String {
        (UserDefaults.standard.string(forKey: "host") ?? "192.168.1.50").trimmingCharacters(in: .whitespaces)
    }

    static func press(_ key: RemoteKey, times: Int = 1) async throws {
        ssip.use(host)
        for _ in 0..<max(1, times) { try await ssip.control("IRCC", key.parameter) }
        try? await Task.sleep(nanoseconds: 150_000_000) // let the last message leave before iOS pauses us
    }

    // Alternates Play and Pause, like the button in the app.
    static func playPause() async throws {
        let playing = UserDefaults.standard.object(forKey: "playing") as? Bool ?? true
        try await press(playing ? .pause : .play)
        UserDefaults.standard.set(!playing, forKey: "playing")
    }

    // On if it's in standby, off if it's on.
    static func power() async throws {
        ssip.use(host)
        let isOn = (try? await ssip.enquire("POWR"))?.hasSuffix("1") ?? true
        try await ssip.control("POWR", isOn ? "0000000000000000" : "0000000000000001")
        try? await Task.sleep(nanoseconds: 150_000_000)
    }

    static func open(_ app: TVAppChoice) async throws {
        helper.host = host
        for package in app.packages {
            if (try? await helper.open(package)) == true { return }
        }
        throw QuickError.couldNotOpen(app.name)
    }
}

enum QuickError: LocalizedError {
    case couldNotOpen(String)
    var errorDescription: String? {
        switch self {
        case .couldNotOpen(let name):
            return "Couldn't open \(name). Check the TV is on and its home screen is up to date."
        }
    }
}


enum TVAppChoice: String, AppEnum {
    case netflix, youtube, primeVideo, jioHotstar

    static let typeDisplayRepresentation: TypeDisplayRepresentation = "TV app"
    static let caseDisplayRepresentations: [TVAppChoice: DisplayRepresentation] = [
        .netflix: "Netflix", .youtube: "YouTube", .primeVideo: "Prime Video", .jioHotstar: "JioHotstar",
    ]

    var name: String {
        switch self {
        case .netflix: return "Netflix"
        case .youtube: return "YouTube"
        case .primeVideo: return "Prime Video"
        case .jioHotstar: return "JioHotstar"
        }
    }

    // The packages the app ships as on Android TVs, most likely first.
    var packages: [String] {
        switch self {
        case .netflix: return ["com.netflix.ninja"]
        case .youtube: return ["com.google.android.youtube.tv", "com.google.android.youtube.googletv"]
        case .primeVideo: return ["com.amazon.amazonvideo.livingroom", "com.amazon.avod.thirdpartyclient"]
        case .jioHotstar: return ["in.startv.hotstartvonly", "in.startv.hotstar", "in.startv.hotstar.dplus.tv"]
        }
    }
}

// MARK: - The actions

struct TVPlayPause: AppIntent {
    static let title: LocalizedStringResource = "Play or Pause TV"
    static let openAppWhenRun = false
    @MainActor func perform() async throws -> some IntentResult {
        try await QuickTV.playPause()
        return .result()
    }
}

struct TVVolumeUp: AppIntent {
    static let title: LocalizedStringResource = "TV Volume Up"
    static let openAppWhenRun = false
    @MainActor func perform() async throws -> some IntentResult {
        try await QuickTV.press(.volumeUp, times: 2)
        return .result()
    }
}

struct TVVolumeDown: AppIntent {
    static let title: LocalizedStringResource = "TV Volume Down"
    static let openAppWhenRun = false
    @MainActor func perform() async throws -> some IntentResult {
        try await QuickTV.press(.volumeDown, times: 2)
        return .result()
    }
}

struct TVMute: AppIntent {
    static let title: LocalizedStringResource = "Mute TV"
    static let openAppWhenRun = false
    @MainActor func perform() async throws -> some IntentResult {
        try await QuickTV.press(.mute)
        return .result()
    }
}

struct TVPower: AppIntent {
    static let title: LocalizedStringResource = "TV On or Off"
    static let openAppWhenRun = false
    @MainActor func perform() async throws -> some IntentResult {
        try await QuickTV.power()
        return .result()
    }
}

struct TVSkipBack: AppIntent {
    static let title: LocalizedStringResource = "TV Skip Back"
    static let openAppWhenRun = false
    @MainActor func perform() async throws -> some IntentResult {
        try await QuickTV.press(.rewind)
        return .result()
    }
}

struct TVSkipForward: AppIntent {
    static let title: LocalizedStringResource = "TV Skip Forward"
    static let openAppWhenRun = false
    @MainActor func perform() async throws -> some IntentResult {
        try await QuickTV.press(.forward)
        return .result()
    }
}

struct TVOpenApp: AppIntent {
    static let title: LocalizedStringResource = "Open App on TV"
    static let openAppWhenRun = false

    @Parameter(title: "App", default: .netflix)
    var app: TVAppChoice

    @MainActor func perform() async throws -> some IntentResult {
        try await QuickTV.open(app)
        return .result()
    }
}

struct RunMoment: AppIntent {
    static let title: LocalizedStringResource = "Start a Moment"
    static let description = IntentDescription("Sets the TV and the lights together, e.g. Movie night.")
    static let openAppWhenRun = false

    @Parameter(title: "Moment", default: .movie)
    var moment: MomentID

    @MainActor func perform() async throws -> some IntentResult {
        await MomentRunner.run(moment)
        return .result()
    }
}

struct LightsOff: AppIntent {
    static let title: LocalizedStringResource = "Turn Lights Off"
    static let openAppWhenRun = false

    @MainActor func perform() async throws -> some IntentResult {
        LightBus().setAllPower(false)
        try? await Task.sleep(nanoseconds: 800_000_000)
        return .result()
    }
}

// For a Shortcuts automation at a time of day (Automation → Time of Day): the bulbs then fade by themselves.
struct BedtimeFade: AppIntent {
    static let title: LocalizedStringResource = "Bedtime Fade"
    static let description = IntentDescription("Every lamp dims slowly to off, by itself, over about 30 minutes.")
    static let openAppWhenRun = false
    @MainActor func perform() async throws -> some IntentResult {
        let bus = LightBus()
        bus.setScene(.bedtime, level: 60)
        try? await Task.sleep(nanoseconds: 800_000_000)
        return .result()
    }
}

struct WakeUpGlow: AppIntent {
    static let title: LocalizedStringResource = "Wake-Up Glow"
    static let description = IntentDescription("Every lamp brightens slowly like a sunrise, by itself, over about 30 minutes.")
    static let openAppWhenRun = false
    @MainActor func perform() async throws -> some IntentResult {
        let bus = LightBus()
        bus.setScene(.wakeUp, level: 100)
        try? await Task.sleep(nanoseconds: 800_000_000)
        return .result()
    }
}

struct TVSleepTimer: AppIntent {
    static let title: LocalizedStringResource = "TV Sleep Timer"
    static let openAppWhenRun = false
    @Parameter(title: "Minutes", default: 30, inclusiveRange: (0, 600))
    var minutes: Int
    @MainActor func perform() async throws -> some IntentResult {
        let host = (UserDefaults.standard.string(forKey: "host") ?? "").trimmingCharacters(in: .whitespaces)
        let helper = TVHelper()
        helper.host = host
        _ = try await helper.sleep(in: minutes)
        return .result()
    }
}

// These show up by themselves in the Shortcuts app, in Siri, and in the list of controls you can put on
// the Lock Screen and in Control Center (pick "Shortcut", then one of these).
struct TVShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(intent: TVPlayPause(),
                    phrases: ["Pause the TV with \(.applicationName)", "Play the TV with \(.applicationName)"],
                    shortTitle: "Play/Pause", systemImageName: "playpause.fill")
        AppShortcut(intent: TVVolumeUp(),
                    phrases: ["Turn the TV up with \(.applicationName)"],
                    shortTitle: "Volume Up", systemImageName: "speaker.plus.fill")
        AppShortcut(intent: TVVolumeDown(),
                    phrases: ["Turn the TV down with \(.applicationName)"],
                    shortTitle: "Volume Down", systemImageName: "speaker.minus.fill")
        AppShortcut(intent: TVMute(),
                    phrases: ["Mute the TV with \(.applicationName)"],
                    shortTitle: "Mute", systemImageName: "speaker.slash.fill")
        AppShortcut(intent: TVPower(),
                    phrases: ["Turn the TV on or off with \(.applicationName)"],
                    shortTitle: "TV Power", systemImageName: "power")
        AppShortcut(intent: TVSkipBack(),
                    phrases: ["Skip back on the TV with \(.applicationName)"],
                    shortTitle: "Skip Back", systemImageName: "backward.fill")
        AppShortcut(intent: TVSkipForward(),
                    phrases: ["Skip forward on the TV with \(.applicationName)"],
                    shortTitle: "Skip Forward", systemImageName: "forward.fill")
        AppShortcut(intent: TVOpenApp(),
                    phrases: ["Open \(\.$app) on the TV with \(.applicationName)",
                              "Open the TV app with \(.applicationName)"],
                    shortTitle: "Open on TV", systemImageName: "play.tv.fill")
        AppShortcut(intent: RunMoment(),
                    phrases: ["Start \(\.$moment) with \(.applicationName)", "\(\.$moment) with \(.applicationName)"],
                    shortTitle: "Moment", systemImageName: "sparkles")
        AppShortcut(intent: LightsOff(),
                    phrases: ["Turn off the lights with \(.applicationName)"],
                    shortTitle: "Lights Off", systemImageName: "lightbulb.slash")
    }
}
