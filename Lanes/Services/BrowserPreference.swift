import Foundation

/// App-wide web browser override. Empty preserves each action's existing behavior.
nonisolated struct BrowserPreference: Sendable {
    static let defaultsKey = "browserApplication"
    let application: String

    static func read(defaults: UserDefaults = .standard) -> BrowserPreference {
        let value = defaults.string(forKey: defaultsKey) ?? ""
        return BrowserPreference(application: value.trimmingCharacters(in: .whitespacesAndNewlines))
    }

    var scriptEnv: [String: String] { ["LANES_BROWSER": application] }

    var usesChromeForTickets: Bool {
        application.isEmpty || application == "Google Chrome"
    }

    /// Arguments go directly to `open`, so app names and URLs are never shell code.
    func openArguments(for url: URL) -> [String] {
        let isWebURL = ["http", "https"].contains(url.scheme?.lowercased() ?? "")
        if isWebURL && !application.isEmpty && application != "default" {
            return ["-a", application, url.absoluteString]
        }
        return [url.absoluteString]
    }
}
