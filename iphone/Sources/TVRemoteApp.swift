import SwiftUI

@main
struct TVRemoteApp: App {
    @StateObject private var tv = Bravia()

    var body: some Scene {
        WindowGroup {
            RemoteView()
                .environmentObject(tv)
                .tint(Theme.neon)
        }
    }
}
