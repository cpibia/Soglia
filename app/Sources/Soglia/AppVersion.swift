import AppKit

enum AppVersion {
    /// The full build version written by scripts/build-app.sh, the same
    /// string written next to sogliad.
    static var build: String {
        Bundle.main.object(forInfoDictionaryKey: "SogliaBuildVersion") as? String ?? "dev"
    }

    static var short: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "dev"
    }
}

/// Opening the app at login through a LaunchAgent in the user's library.
/// SMAppService would be the modern route, but it refuses to register an app
/// signed ad hoc, which is how Soglia is built.
enum LoginItem {
    private static let label = "app.soglia.app"
    private static let configuredKey = "loginItemConfigured"

    private static var plistURL: URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/LaunchAgents/\(label).plist")
    }

    static var isEnabled: Bool {
        FileManager.default.fileExists(atPath: plistURL.path)
    }

    static func set(_ enabled: Bool) throws {
        guard enabled else {
            if isEnabled {
                try FileManager.default.removeItem(at: plistURL)
            }
            return
        }
        let job: [String: Any] = [
            "Label": label,
            "ProgramArguments": ["/usr/bin/open", "-g", Bundle.main.bundlePath],
            "RunAtLoad": true,
            "LimitLoadToSessionType": "Aqua",
        ]
        let data = try PropertyListSerialization.data(fromPropertyList: job, format: .xml, options: 0)
        try FileManager.default.createDirectory(at: plistURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        try data.write(to: plistURL, options: .atomic)
    }

    /// Turns the login item on the first time the installed app runs; after
    /// that the user's choice stands.
    static func enableOnFirstInstalledLaunch() {
        guard Bundle.main.bundlePath.hasPrefix("/Applications/"),
              !UserDefaults.standard.bool(forKey: configuredKey) else { return }
        do {
            try set(true)
            UserDefaults.standard.set(true, forKey: configuredKey)
        } catch {
            NSLog("Soglia: login item not created: %@", error.localizedDescription)
        }
    }
}

extension NSWindow {
    /// Brings the window to the front for an app with no Dock icon. macOS
    /// activates such an app only cooperatively, so the window is also
    /// ordered front on its own; one click on it then gives it the keyboard.
    func showFromMenuBar() {
        orderFrontRegardless()
        makeKey()
        NSApp.activate(ignoringOtherApps: true)
    }
}
