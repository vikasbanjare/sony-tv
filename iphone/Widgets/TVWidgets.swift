import AppIntents
import SwiftUI
import WidgetKit

// Widgets and controls for the TV remote, working without opening the app:
//   Home Screen: a small widget (play/pause and volume) and a medium one (apps, navigation, volume).
//   Lock Screen: a rectangular widget (volume down, play/pause, volume up) and a round play/pause.
//   Control Center and the Lock Screen's control slots: Play/Pause, Volume Up, Volume Down, Mute,
//   TV Power, each found under "TV Remote" when you add a control.
// They talk to the TV at its fixed address, 192.168.1.50 (reserved for it on the router).

@main
struct TVRemoteWidgets: WidgetBundle {
    var body: some Widget {
        RemoteWidget()
        PlayPauseControl()
        VolumeUpControl()
        VolumeDownControl()
        MuteControl()
        PowerControl()
    }
}

// MARK: - The buttons

enum WidgetButton: String, AppEnum {
    case playPause, volumeUp, volumeDown, mute, power, back, home, ok, netflix, youtube

    static let typeDisplayRepresentation: TypeDisplayRepresentation = "TV button"
    static let caseDisplayRepresentations: [WidgetButton: DisplayRepresentation] = [
        .playPause: "Play/Pause", .volumeUp: "Volume Up", .volumeDown: "Volume Down", .mute: "Mute",
        .power: "TV Power", .back: "Back", .home: "Home", .ok: "OK", .netflix: "Netflix", .youtube: "YouTube",
    ]
}

struct TVButtonIntent: AppIntent {
    static let title: LocalizedStringResource = "Press a TV Button"
    static let isDiscoverable = false // the app's own actions are what Shortcuts and Siri show

    @Parameter(title: "Button")
    var button: WidgetButton

    init() { button = .playPause }
    init(_ button: WidgetButton) { self.button = button }

    @MainActor
    func perform() async throws -> some IntentResult {
        try await WidgetTV.press(button)
        return .result()
    }
}

// Connects to the TV, sends the one button, and lets go.
@MainActor
enum WidgetTV {
    static let host = "192.168.1.50"

    static func press(_ button: WidgetButton) async throws {
        let ssip = SimpleIP()
        ssip.use(host)
        defer { ssip.close(BraviaError.noAnswer) }
        switch button {
        case .playPause:
            let playing = UserDefaults.standard.object(forKey: "playing") as? Bool ?? true
            try await ssip.control("IRCC", (playing ? RemoteKey.pause : RemoteKey.play).parameter)
            UserDefaults.standard.set(!playing, forKey: "playing")
        case .power:
            let isOn = (try? await ssip.enquire("POWR"))?.hasSuffix("1") ?? true
            try await ssip.control("POWR", isOn ? "0000000000000000" : "0000000000000001")
        case .netflix, .youtube:
            let helper = TVHelper()
            helper.host = host
            let packages = button == .netflix ? ["com.netflix.ninja"]
                : ["com.google.android.youtube.tv", "com.google.android.youtube.googletv"]
            for package in packages {
                if (try? await helper.open(package)) == true { break }
            }
        default:
            let key: RemoteKey
            switch button {
            case .volumeUp: key = .volumeUp
            case .volumeDown: key = .volumeDown
            case .mute: key = .mute
            case .back: key = .back
            case .home: key = .home
            default: key = .ok
            }
            try await ssip.control("IRCC", key.parameter)
        }
        try? await Task.sleep(nanoseconds: 150_000_000) // let the message leave before iOS pauses us
    }
}

// MARK: - Home Screen and Lock Screen widget

struct Entry: TimelineEntry {
    let date: Date
}

struct StaticProvider: TimelineProvider {
    func placeholder(in context: Context) -> Entry { Entry(date: Date()) }
    func getSnapshot(in context: Context, completion: @escaping (Entry) -> Void) { completion(Entry(date: Date())) }
    func getTimeline(in context: Context, completion: @escaping (Timeline<Entry>) -> Void) {
        completion(Timeline(entries: [Entry(date: Date())], policy: .never))
    }
}

struct RemoteWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "com.petcat.tvremote.remote", provider: StaticProvider()) { _ in
            RemoteWidgetView()
        }
        .configurationDisplayName("TV Remote")
        .description("Play, pause, volume and your apps, right from here.")
        .supportedFamilies([.systemSmall, .systemMedium, .accessoryRectangular, .accessoryCircular])
    }
}

struct RemoteWidgetView: View {
    @Environment(\.widgetFamily) private var family
    @Environment(\.colorScheme) private var scheme

    private var ink: Color { scheme == .dark ? .white : Color(widgetHex: 0x262626) }
    private var soft: Color { scheme == .dark ? .white.opacity(0.55) : Color(widgetHex: 0x9B9B9B) }

    var body: some View {
        switch family {
        case .accessoryCircular:
            Button(intent: TVButtonIntent(.playPause)) {
                Image(systemName: "playpause.fill").font(.system(size: 20, weight: .medium))
            }
            .buttonStyle(.plain)
            .containerBackground(for: .widget) { AccessoryWidgetBackground() }
        case .accessoryRectangular:
            HStack {
                key(.volumeDown, "speaker.minus", plain: true)
                Spacer()
                key(.playPause, "playpause.fill", plain: true)
                Spacer()
                key(.volumeUp, "speaker.plus", plain: true)
            }
            .font(.system(size: 18, weight: .medium))
            .containerBackground(for: .widget) { Color.clear }
        case .systemMedium:
            medium
                .containerBackground(for: .widget) { background }
        default:
            small
                .containerBackground(for: .widget) { background }
        }
    }

    // Small: the TV's name, a big play/pause, and volume down / up.
    private var small: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 5) {
                Circle().fill(Color(widgetHex: 0x6FD34F)).frame(width: 6, height: 6)
                Text("Sony TV").font(.system(size: 13)).foregroundStyle(soft)
            }
            Spacer(minLength: 0)
            HStack {
                Spacer()
                Button(intent: TVButtonIntent(.playPause)) {
                    Image(systemName: "playpause.fill")
                        .font(.system(size: 20, weight: .medium))
                        .foregroundStyle(scheme == .dark ? Color.black : Color.white)
                        .frame(width: 58, height: 58)
                        .background(Circle().fill(scheme == .dark ? Color.white : Color(widgetHex: 0x232323)))
                }
                .buttonStyle(.plain)
                Spacer()
            }
            Spacer(minLength: 0)
            HStack(spacing: 8) {
                key(.volumeDown, "minus")
                key(.volumeUp, "plus")
            }
        }
    }

    // Medium: Netflix and YouTube, Back / Home / OK / Mute, and volume with play/pause.
    private var medium: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 5) {
                Circle().fill(Color(widgetHex: 0x6FD34F)).frame(width: 6, height: 6)
                Text("Sony BRAVIA").font(.system(size: 13)).foregroundStyle(soft)
                Spacer()
                app(.netflix, "Netflix")
                app(.youtube, "YouTube")
            }
            HStack(spacing: 8) {
                key(.back, "chevron.left")
                key(.home, "house")
                key(.ok, "circle")
                key(.mute, "speaker.slash")
            }
            HStack(spacing: 8) {
                key(.volumeDown, "minus")
                Button(intent: TVButtonIntent(.playPause)) {
                    Image(systemName: "playpause.fill")
                        .font(.system(size: 16, weight: .medium))
                        .foregroundStyle(scheme == .dark ? Color.black : Color.white)
                        .frame(maxWidth: .infinity, minHeight: 40)
                        .background(Capsule().fill(scheme == .dark ? Color.white : Color(widgetHex: 0x232323)))
                }
                .buttonStyle(.plain)
                key(.volumeUp, "plus")
            }
        }
    }

    // A thin icon in a soft pill (or bare, on the Lock Screen).
    private func key(_ button: WidgetButton, _ symbol: String, plain: Bool = false) -> some View {
        Button(intent: TVButtonIntent(button)) {
            Image(systemName: symbol)
                .font(.system(size: plain ? 18 : 16, weight: plain ? .medium : .light))
                .foregroundStyle(plain ? Color.primary : ink)
                .frame(maxWidth: plain ? nil : .infinity, minHeight: plain ? 30 : 40)
                .padding(.horizontal, plain ? 6 : 0)
                .background {
                    if !plain {
                        Capsule().fill(scheme == .dark ? Color.white.opacity(0.1) : Color.white)
                    }
                }
        }
        .buttonStyle(.plain)
    }

    private func app(_ button: WidgetButton, _ name: String) -> some View {
        Button(intent: TVButtonIntent(button)) {
            Text(name)
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(ink)
                .padding(.horizontal, 10)
                .frame(height: 26)
                .background(Capsule().fill(scheme == .dark ? Color.white.opacity(0.1) : Color.white))
        }
        .buttonStyle(.plain)
    }

    private var background: some View {
        LinearGradient(colors: scheme == .dark ? [Color(widgetHex: 0x0C2C17), Color(widgetHex: 0x050806)]
                                               : [Color(widgetHex: 0xF4F4F2), Color(widgetHex: 0xE7E7E5)],
                       startPoint: .top, endPoint: .bottom)
    }
}

// MARK: - Controls (Control Center and the Lock Screen's control slots)

struct PlayPauseControl: ControlWidget {
    var body: some ControlWidgetConfiguration {
        StaticControlConfiguration(kind: "com.petcat.tvremote.playpause") {
            ControlWidgetButton(action: TVButtonIntent(.playPause)) {
                Label("TV Play/Pause", systemImage: "playpause.fill")
            }
        }
        .displayName("TV Play/Pause")
        .description("Play or pause what's on the TV.")
    }
}

struct VolumeUpControl: ControlWidget {
    var body: some ControlWidgetConfiguration {
        StaticControlConfiguration(kind: "com.petcat.tvremote.volumeup") {
            ControlWidgetButton(action: TVButtonIntent(.volumeUp)) {
                Label("TV Volume Up", systemImage: "speaker.plus.fill")
            }
        }
        .displayName("TV Volume Up")
        .description("Turn the TV up.")
    }
}

struct VolumeDownControl: ControlWidget {
    var body: some ControlWidgetConfiguration {
        StaticControlConfiguration(kind: "com.petcat.tvremote.volumedown") {
            ControlWidgetButton(action: TVButtonIntent(.volumeDown)) {
                Label("TV Volume Down", systemImage: "speaker.minus.fill")
            }
        }
        .displayName("TV Volume Down")
        .description("Turn the TV down.")
    }
}

struct MuteControl: ControlWidget {
    var body: some ControlWidgetConfiguration {
        StaticControlConfiguration(kind: "com.petcat.tvremote.mute") {
            ControlWidgetButton(action: TVButtonIntent(.mute)) {
                Label("TV Mute", systemImage: "speaker.slash.fill")
            }
        }
        .displayName("TV Mute")
        .description("Mute or unmute the TV.")
    }
}

struct PowerControl: ControlWidget {
    var body: some ControlWidgetConfiguration {
        StaticControlConfiguration(kind: "com.petcat.tvremote.power") {
            ControlWidgetButton(action: TVButtonIntent(.power)) {
                Label("TV Power", systemImage: "power")
            }
        }
        .displayName("TV Power")
        .description("Switch the TV on or off.")
    }
}

extension Color {
    init(widgetHex hex: UInt32) {
        self.init(red: Double((hex >> 16) & 0xFF) / 255, green: Double((hex >> 8) & 0xFF) / 255,
                  blue: Double(hex & 0xFF) / 255)
    }
}
