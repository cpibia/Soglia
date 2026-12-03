import Foundation
import IOKit.ps
import PowerUIBridge
import SogliaKit
import notify

/// The macOS charge limit. PowerUIAgent keeps it in root's preferences and
/// enforces whatever value is stored there once it is told the defaults
/// changed; System Settings only offers 80% and up, the agent itself does not
/// care. macOS resets these values now and then, which is why the controller
/// checks them on every tick.
enum NativeLimit {
    private static let domain = "com.apple.smartcharging.topoffprotection"
    private static let featureKey = "MCLFeatureState"
    private static let limitKey = "mclLimitValue"
    private static let temporaryDisableKey = "MCLTempDisabledUntilDate"
    private static let changeNotification = "com.apple.smartcharging.defaultschanged"
    static let agentPath = "/usr/libexec/PowerUIAgent"

    static func read() -> NativeLimitStatus {
        CFPreferencesSynchronize(domain as CFString, kCFPreferencesCurrentUser, kCFPreferencesAnyHost)
        let agent = powerui_status()
        return NativeLimitStatus(
            featureState: value(featureKey) as? Int,
            limitValue: value(limitKey) as? Int,
            tempDisabledUntil: value(temporaryDisableKey) as? Date,
            agentEnabled: agent.available ? agent.enabled : nil,
            agentLimit: agent.available ? Int(agent.limit) : nil
        )
    }

    /// Stores the limit and clears a pending "charge to full now" from the
    /// battery menu. The feature stays on even at 100: PowerUIAgent hands
    /// powerd a charge limit when the adapter is plugged in, moves it only
    /// while the feature is on and drops it only on unplug, so turning the
    /// feature off leaves charging held at the old limit.
    static func write(limit: Int) -> Bool {
        store(enabled: true, limit: min(max(limit, 1), 100))
    }

    /// Turns the macOS limit off. A limit already handed to powerd still
    /// holds until the adapter is unplugged.
    static func turnOff() -> Bool {
        store(enabled: false, limit: 100)
    }

    /// The agent reloads its settings on the defaults notification but
    /// applies them to powerd only when it next handles a power source
    /// update, which may not come while the battery is held at its limit.
    static func announce() {
        notify_post(changeNotification)
        notify_post(kIOPSNotifyPowerSource)
    }

    private static func store(enabled: Bool, limit: Int) -> Bool {
        set(featureKey, (enabled ? 1 : 0) as CFNumber)
        set(limitKey, limit as CFNumber)
        set(temporaryDisableKey, nil)
        let saved = CFPreferencesSynchronize(domain as CFString, kCFPreferencesCurrentUser, kCFPreferencesAnyHost)
        announce()
        return saved
    }

    private static func value(_ key: String) -> CFPropertyList? {
        CFPreferencesCopyValue(key as CFString, domain as CFString, kCFPreferencesCurrentUser, kCFPreferencesAnyHost)
    }

    private static func set(_ key: String, _ value: CFPropertyList?) {
        CFPreferencesSetValue(key as CFString, value, domain as CFString, kCFPreferencesCurrentUser, kCFPreferencesAnyHost)
    }
}
