import Foundation
import Network

// iOS asks "Allow TV Remote to find devices on your local network?" the first time an app looks for
// devices, and lists the app under Settings → Privacy & Security → Local Network only after that.
// Browsing briefly at launch makes the question appear straight away, instead of the first button
// press silently waiting for an answer.
@MainActor
enum LocalNetwork {
    private static var browser: NWBrowser?

    static func askPermission() {
        guard browser == nil else { return }
        let found = NWBrowser(for: .bonjour(type: "_http._tcp", domain: nil), using: NWParameters())
        found.stateUpdateHandler = { _ in }
        found.browseResultsChangedHandler = { _, _ in }
        found.start(queue: .main)
        browser = found
        Task {
            try? await Task.sleep(nanoseconds: 10_000_000_000)
            browser?.cancel()
            browser = nil
        }
    }
}
