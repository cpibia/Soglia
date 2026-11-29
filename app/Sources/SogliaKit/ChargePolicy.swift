import Foundation

public struct ControlInput: Sendable {
    public var reading: BatteryReading
    public var settings: ChargeSettings
    public var topUpActive: Bool
    /// The decision of the previous tick, for hysteresis.
    public var heatPaused: Bool
    public var adapterCut: Bool

    public init(reading: BatteryReading, settings: ChargeSettings, topUpActive: Bool, heatPaused: Bool, adapterCut: Bool) {
        self.reading = reading
        self.settings = settings
        self.topUpActive = topUpActive
        self.heatPaused = heatPaused
        self.adapterCut = adapterCut
    }
}

public struct ControlDecision: Equatable, Sendable {
    /// The limit to hand to macOS; 100 turns its limit off.
    public var nativeLimit: Int
    public var cutAdapter: Bool
    /// Whether the battery is too warm, kept for the hysteresis of the next
    /// tick; charging only pauses for it while below the target.
    public var heatPaused: Bool
    public var state: ChargeState
}

/// Decides, from one battery reading, what limit macOS should hold and
/// whether the adapter should be cut. Pure, so every tick is reproducible.
public enum ChargePolicy {
    /// Below this level the adapter is never cut, whatever the settings.
    public static let dischargeFloor = 15
    /// Discharging starts this many points above the limit, so the rounding
    /// of a battery held at its limit does not toggle the adapter.
    public static let dischargeStartMargin = 2
    /// Charging resumes after a heat pause once the battery is this many
    /// degrees below the threshold.
    public static let heatResumeMargin = 2.0
    /// PowerUIAgent stops charging at the limit; a limit under the current
    /// level keeps it there, and below this value it is not trusted.
    public static let minimumNativeLimit = 10

    public static func decide(_ input: ControlInput) -> ControlDecision {
        let settings = input.settings.clamped
        let reading = input.reading
        let target = input.topUpActive ? 100 : settings.limit

        let hot = isHot(input, settings: settings)
        let pausing = hot && reading.percent < target
        let nativeLimit = pausing ? max(reading.percent, minimumNativeLimit) : target

        let cutAdapter = shouldCutAdapter(input, settings: settings)

        let state: ChargeState
        if cutAdapter {
            state = .discharging
        } else if !reading.externalConnected {
            state = .onBattery
        } else if pausing {
            state = .heatPaused
        } else if input.topUpActive {
            state = .toppingUp
        } else if reading.isCharging {
            state = .charging
        } else {
            state = .holding
        }
        return ControlDecision(nativeLimit: nativeLimit, cutAdapter: cutAdapter, heatPaused: hot, state: state)
    }

    private static func isHot(_ input: ControlInput, settings: ChargeSettings) -> Bool {
        guard settings.heatProtection, let temperature = input.reading.temperature else { return false }
        let threshold = Double(settings.maxTemperature)
        if input.heatPaused {
            return temperature > threshold - heatResumeMargin
        }
        return temperature >= threshold
    }

    private static func shouldCutAdapter(_ input: ControlInput, settings: ChargeSettings) -> Bool {
        let percent = input.reading.percent
        guard settings.dischargeToLimit, !input.topUpActive, settings.limit < 100, percent > dischargeFloor else {
            return false
        }
        if input.adapterCut {
            return percent > settings.limit
        }
        return input.reading.externalConnected && percent >= settings.limit + dischargeStartMargin
    }
}

/// When a requested top up to 100% ends on its own.
public enum TopUpPolicy {
    public static let maximumDuration: TimeInterval = 24 * 3600
    /// Unplugging at or above this level means the full charge was used.
    public static let unplugLevel = 95

    public static func isFinished(startedAt start: Date, now: Date, reading: BatteryReading) -> Bool {
        if now.timeIntervalSince(start) >= maximumDuration {
            return true
        }
        return !reading.externalConnected && reading.percent >= unplugLevel
    }
}
