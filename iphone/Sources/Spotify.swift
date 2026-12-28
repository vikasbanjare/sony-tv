import AuthenticationServices
import CryptoKit
import SwiftUI

// Spotify on any Spotify Connect speaker (an Echo, a Sonos, the Mac, the TV...), through your Spotify account:
// what's playing, play/pause, skip, volume, and moving playback to another speaker. Needs Spotify Premium and a
// free app of your own at developer.spotify.com (its Client ID), because Spotify no longer gives out shared keys.
@MainActor
final class SpotifyLink: NSObject, ObservableObject, ASWebAuthenticationPresentationContextProviding {
    struct Device: Identifiable, Hashable { let id: String; let name: String; let active: Bool; let volume: Int? }
    struct Playing: Equatable { let title: String; let artist: String; let isPlaying: Bool; let device: String; let volume: Int? }

    static let shared = SpotifyLink()
    static let redirect = "tvremote://spotify"

    @Published var clientID = UserDefaults.standard.string(forKey: "spotifyClientID") ?? "" {
        didSet { UserDefaults.standard.set(clientID.trimmingCharacters(in: .whitespaces), forKey: "spotifyClientID") }
    }
    @Published private(set) var signedIn = !Keychain.load("spotify").isEmpty
    @Published private(set) var playing: Playing?
    @Published private(set) var devices: [Device] = []
    @Published private(set) var problem: String?

    private var access = ""
    private var expires = Date.distantPast
    private var poller: Task<Void, Never>?

    // MARK: Sign in (PKCE: no secret on the phone)

    func signIn() {
        problem = nil
        let id = clientID.trimmingCharacters(in: .whitespaces)
        guard !id.isEmpty else { problem = "Paste your Client ID first."; return }
        let verifier = Self.randomString(64)
        let challenge = Data(SHA256.hash(data: Data(verifier.utf8))).base64URL
        var parts = URLComponents(string: "https://accounts.spotify.com/authorize")!
        parts.queryItems = [
            .init(name: "client_id", value: id), .init(name: "response_type", value: "code"),
            .init(name: "redirect_uri", value: Self.redirect), .init(name: "code_challenge_method", value: "S256"),
            .init(name: "code_challenge", value: challenge),
            .init(name: "scope", value: "user-read-playback-state user-modify-playback-state user-read-currently-playing"),
        ]
        let session = ASWebAuthenticationSession(url: parts.url!, callbackURLScheme: "tvremote") { [weak self] url, error in
            MainActor.assumeIsolated {
                guard let self else { return }
                guard let url, let code = URLComponents(url: url, resolvingAgainstBaseURL: false)?
                    .queryItems?.first(where: { $0.name == "code" })?.value else {
                    if error != nil { self.problem = "Sign-in was cancelled." }
                    return
                }
                Task { await self.token(["grant_type": "authorization_code", "code": code, "redirect_uri": Self.redirect,
                                         "client_id": id, "code_verifier": verifier]) }
            }
        }
        session.presentationContextProvider = self
        session.start()
    }

    func signOut() {
        Keychain.save("", "spotify")
        access = ""
        signedIn = false
        playing = nil
        devices = []
    }

    nonisolated func presentationAnchor(for session: ASWebAuthenticationSession) -> ASPresentationAnchor {
        MainActor.assumeIsolated {
            UIApplication.shared.connectedScenes.compactMap { ($0 as? UIWindowScene)?.keyWindow }.first ?? ASPresentationAnchor()
        }
    }

    private func token(_ form: [String: String]) async {
        var request = URLRequest(url: URL(string: "https://accounts.spotify.com/api/token")!)
        request.httpMethod = "POST"
        request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        request.httpBody = form.map { "\($0.key)=\($0.value.addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? "")" }
            .joined(separator: "&").data(using: .utf8)
        guard let (data, _) = try? await URLSession.shared.data(for: request),
              let json = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              let token = json["access_token"] as? String else {
            problem = "Spotify didn't accept the sign-in. Check the Client ID and that the Redirect URI is \(Self.redirect)."
            if form["grant_type"] == "refresh_token" { signOut() }
            return
        }
        access = token
        expires = Date().addingTimeInterval(Double(json["expires_in"] as? Int ?? 3600) - 60)
        if let refresh = json["refresh_token"] as? String { Keychain.save(refresh, "spotify") }
        signedIn = true
        problem = nil
        await refresh()
    }

    private func ensureToken() async -> Bool {
        if !access.isEmpty, Date() < expires { return true }
        let refresh = Keychain.load("spotify")
        guard !refresh.isEmpty, !clientID.isEmpty else { return false }
        await token(["grant_type": "refresh_token", "refresh_token": refresh, "client_id": clientID])
        return !access.isEmpty
    }

    // MARK: The player

    func start() {
        guard poller == nil else { return }
        poller = Task { [weak self] in
            while !Task.isCancelled {
                await self?.refresh()
                try? await Task.sleep(nanoseconds: 5_000_000_000)
            }
        }
    }

    func stop() { poller?.cancel(); poller = nil }

    func refresh() async {
        guard signedIn, await ensureToken() else { return }
        if let json = await call("GET", "/me/player") as? [String: Any] {
            let item = json["item"] as? [String: Any]
            let artists = (item?["artists"] as? [[String: Any]])?.compactMap { $0["name"] as? String }.joined(separator: ", ")
            let device = json["device"] as? [String: Any]
            playing = Playing(title: item?["name"] as? String ?? "Nothing playing", artist: artists ?? "",
                              isPlaying: json["is_playing"] as? Bool ?? false, device: device?["name"] as? String ?? "",
                              volume: device?["volume_percent"] as? Int)
        } else {
            playing = nil
        }
        if let json = await call("GET", "/me/player/devices") as? [String: Any], let list = json["devices"] as? [[String: Any]] {
            devices = list.compactMap { d in
                guard let id = d["id"] as? String, let name = d["name"] as? String else { return nil }
                return Device(id: id, name: name, active: d["is_active"] as? Bool ?? false, volume: d["volume_percent"] as? Int)
            }
        }
    }

    func playPause() {
        let now = playing?.isPlaying ?? false
        send("PUT", now ? "/me/player/pause" : "/me/player/play")
    }
    func next() { send("POST", "/me/player/next") }
    func previous() { send("POST", "/me/player/previous") }
    func volume(_ percent: Int) { send("PUT", "/me/player/volume?volume_percent=\(max(0, min(100, percent)))", refresh: false) }
    func play(on device: Device) { send("PUT", "/me/player", body: ["device_ids": [device.id], "play": true]) }

    private func send(_ method: String, _ path: String, body: [String: Any]? = nil, refresh: Bool = true) {
        Task {
            guard await ensureToken() else { return }
            _ = await call(method, path, body: body)
            if refresh {
                try? await Task.sleep(nanoseconds: 400_000_000)
                await self.refresh()
            }
        }
    }

    private func call(_ method: String, _ path: String, body: [String: Any]? = nil) async -> Any? {
        var request = URLRequest(url: URL(string: "https://api.spotify.com/v1" + path)!)
        request.httpMethod = method
        request.setValue("Bearer \(access)", forHTTPHeaderField: "Authorization")
        if let body {
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.httpBody = try? JSONSerialization.data(withJSONObject: body)
        } else if method != "GET" {
            request.httpBody = Data()
        }
        guard let (data, response) = try? await URLSession.shared.data(for: request),
              let http = response as? HTTPURLResponse else { return nil }
        if http.statusCode == 403 { problem = "Spotify only allows these controls with Premium." }
        if http.statusCode == 404, method != "GET" { problem = "No Spotify speaker is active. Pick one from the menu." }
        guard (200..<300).contains(http.statusCode), !data.isEmpty else { return nil }
        return try? JSONSerialization.jsonObject(with: data)
    }

    private static func randomString(_ length: Int) -> String {
        let chars = Array("ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~")
        return String((0..<length).map { _ in chars.randomElement()! })
    }
}

private extension Data {
    var base64URL: String {
        base64EncodedString().replacingOccurrences(of: "+", with: "-").replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
    }
}

// One slim row: set up, or what's playing (and where) with back / play / next and a speaker menu.
struct SpotifyStrip: View {
    @ObservedObject var spotify = SpotifyLink.shared
    @Environment(\.colorScheme) private var scheme
    @State private var setup = false

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: "music.note")
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(Look.green(scheme))
                .frame(width: 30)
            if spotify.signedIn, let now = spotify.playing {
                VStack(alignment: .leading, spacing: 1) {
                    Text(now.title).font(.system(size: 14, weight: .medium)).lineLimit(1)
                    Text([now.artist, now.device].filter { !$0.isEmpty }.joined(separator: " · "))
                        .font(.system(size: 12)).foregroundStyle(Look.mute(scheme)).lineLimit(1)
                }
                Spacer(minLength: 0)
                small("backward.fill") { spotify.previous() }
                small(now.isPlaying ? "pause.fill" : "play.fill") { spotify.playPause() }
                small("forward.fill") { spotify.next() }
                speakerMenu
            } else if spotify.signedIn {
                Text(spotify.problem ?? "Spotify: nothing playing").font(.system(size: 13)).foregroundStyle(Look.mute(scheme))
                    .lineLimit(2)
                Spacer(minLength: 0)
                speakerMenu
            } else {
                Text("Spotify on your speakers").font(.system(size: 14))
                Spacer(minLength: 0)
                Button("Set up") { haptic(); setup = true }
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(Color.black.opacity(0.85))
                    .padding(.horizontal, 14)
                    .frame(height: 32)
                    .background(Capsule().fill(Look.green(scheme)))
                    .buttonStyle(.plain)
            }
        }
        .foregroundStyle(Look.ink(scheme))
        .padding(.leading, 10)
        .padding(.trailing, 6)
        .frame(minHeight: 54)
        .glass(27)
        .task { spotify.start() }
        .onDisappear { spotify.stop() }
        .sheet(isPresented: $setup) { SpotifySetup().presentationDetents([.medium, .large]) }
    }

    private var speakerMenu: some View {
        Menu {
            Section("Play on") {
                ForEach(spotify.devices) { device in
                    Button { spotify.play(on: device) } label: {
                        Label(device.name, systemImage: device.active ? "checkmark" : "hifispeaker")
                    }
                }
            }
            if let volume = spotify.playing?.volume {
                Section("Volume \(volume)%") {
                    Button("Louder", systemImage: "speaker.plus") { spotify.volume(volume + 10) }
                    Button("Quieter", systemImage: "speaker.minus") { spotify.volume(volume - 10) }
                }
            }
            Button("Sign out of Spotify", role: .destructive) { spotify.signOut() }
        } label: {
            Image(systemName: "hifispeaker.2").font(.system(size: 14)).frame(width: 36, height: 36)
        }
        .accessibilityLabel("Spotify speakers and volume")
    }

    private func small(_ symbol: String, _ action: @escaping () -> Void) -> some View {
        Button { haptic(); action() } label: {
            Image(systemName: symbol).font(.system(size: 14)).frame(width: 34, height: 36)
        }
        .buttonStyle(Pressable())
    }
}

// Three short steps, once.
struct SpotifySetup: View {
    @ObservedObject var spotify = SpotifyLink.shared
    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Spotify").font(.system(size: 28, weight: .light))
            step(1, "On developer.spotify.com/dashboard, tap Create app. Any name. Redirect URI: tvremote://spotify. Tick Web API, then Save.")
            step(2, "Open the app's Settings, copy its Client ID and paste it here.")
            TextField("Client ID", text: $spotify.clientID)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .font(.system(size: 16, design: .monospaced))
                .padding(.horizontal, 14)
                .frame(height: 46)
                .glass(23)
            step(3, "Sign in with your Spotify Premium account.")
            Button {
                spotify.signIn()
            } label: {
                Text(spotify.signedIn ? "Signed in ✓" : "Sign in to Spotify")
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(Color.black.opacity(0.85))
                    .frame(maxWidth: .infinity)
                    .frame(height: 48)
                    .background(Capsule().fill(Look.green(scheme)))
            }
            .buttonStyle(.plain)
            if let problem = spotify.problem {
                Text(problem).font(.system(size: 13)).foregroundStyle(Look.mute(scheme))
            }
            Spacer(minLength: 0)
        }
        .foregroundStyle(Look.ink(scheme))
        .padding(22)
        .onChange(of: spotify.signedIn) { _, now in if now { dismiss() } }
    }

    private func step(_ n: Int, _ text: String) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Text("\(n)").font(.system(size: 13, weight: .semibold)).frame(width: 22, height: 22)
                .background(Circle().fill(Look.ink(scheme).opacity(0.1)))
            Text(text).font(.system(size: 14)).foregroundStyle(Look.mute(scheme))
        }
    }
}
