import SwiftUI

@main
struct TVRemoteApp: App {
    @StateObject private var tv = Bravia()
    // "system", "light" or "dark", chosen in Remote Settings.
    @AppStorage("appearance") private var appearance = "system"

    var body: some Scene {
        WindowGroup {
            RemoteView()
                .environmentObject(tv)
                .tint(Theme.green)
                .preferredColorScheme(appearance == "light" ? .light : appearance == "dark" ? .dark : nil)
        }
    }
}
