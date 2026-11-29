import Foundation

/// What the user chooses: the charge limit and how Soglia enforces it.
public struct ChargeSettings: Codable, Equatable, Sendable {
    public static let limitRange = 20...100
    public static let temperatureRange = 30...45
    public static let `default` = ChargeSettings()

    public var limit: Int
    /// Cuts the adapter while the battery is above the limit, so it runs
    /// down to it instead of staying high.
    public var dischargeToLimit: Bool
    public var heatProtection: Bool
    /// Battery temperature, in degrees Celsius, above which charging pauses.
    public var maxTemperature: Int

    public init(limit: Int = 80, dischargeToLimit: Bool = true, heatProtection: Bool = true, maxTemperature: Int = 35) {
        self.limit = limit
        self.dischargeToLimit = dischargeToLimit
        self.heatProtection = heatProtection
        self.maxTemperature = maxTemperature
    }

    /// Settings written by an older build may miss newer keys.
    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let fallback = ChargeSettings.default
        limit = try container.decodeIfPresent(Int.self, forKey: .limit) ?? fallback.limit
        dischargeToLimit = try container.decodeIfPresent(Bool.self, forKey: .dischargeToLimit) ?? fallback.dischargeToLimit
        heatProtection = try container.decodeIfPresent(Bool.self, forKey: .heatProtection) ?? fallback.heatProtection
        maxTemperature = try container.decodeIfPresent(Int.self, forKey: .maxTemperature) ?? fallback.maxTemperature
    }

    public var clamped: ChargeSettings {
        var copy = self
        copy.limit = min(max(limit, Self.limitRange.lowerBound), Self.limitRange.upperBound)
        copy.maxTemperature = min(max(maxTemperature, Self.temperatureRange.lowerBound), Self.temperatureRange.upperBound)
        return copy
    }
}

/// One reading of the battery and the power adapter.
public struct BatteryReading: Codable, Equatable, Sendable {
    public var percent: Int
    public var isCharging: Bool
    /// False while Soglia cuts the adapter, even if the cable is plugged in.
    public var externalConnected: Bool
    public var fullyCharged: Bool
    /// Degrees Celsius; nil when the sensor could not be read.
    public var temperature: Double?
    public var cycleCount: Int
    /// Capacities in mAh.
    public var designCapacity: Int
    public var nominalCapacity: Int
    public var fullChargeCapacity: Int
    public var voltage: Int
    /// mA, negative while discharging.
    public var amperage: Int
    public var adapterWatts: Int?
    /// Minutes to empty or to full as macOS estimates them; nil while it is
    /// still calculating.
    public var timeRemaining: Int?

    public init(
        percent: Int, isCharging: Bool, externalConnected: Bool, fullyCharged: Bool = false,
        temperature: Double? = nil, cycleCount: Int = 0, designCapacity: Int = 0, nominalCapacity: Int = 0,
        fullChargeCapacity: Int = 0, voltage: Int = 0, amperage: Int = 0, adapterWatts: Int? = nil,
        timeRemaining: Int? = nil
    ) {
        self.percent = percent
        self.isCharging = isCharging
        self.externalConnected = externalConnected
        self.fullyCharged = fullyCharged
        self.temperature = temperature
        self.cycleCount = cycleCount
        self.designCapacity = designCapacity
        self.nominalCapacity = nominalCapacity
        self.fullChargeCapacity = fullChargeCapacity
        self.voltage = voltage
        self.amperage = amperage
        self.adapterWatts = adapterWatts
        self.timeRemaining = timeRemaining
    }

    /// Capacity left compared to a new battery, the figure macOS shows as
    /// maximum capacity.
    public var health: Double? {
        guard designCapacity > 0, nominalCapacity > 0 else { return nil }
        return Double(nominalCapacity) / Double(designCapacity)
    }

    /// Watts flowing into (positive) or out of (negative) the battery.
    public var power: Double {
        Double(voltage) * Double(amperage) / 1_000_000
    }
}

public enum ChargeState: String, Codable, Sendable {
    case charging
    case holding
    case discharging
    case heatPaused
    case toppingUp
    case onBattery
}

/// The macOS charge limit as PowerUIAgent stores it and as it reports it.
public struct NativeLimitStatus: Codable, Equatable, Sendable {
    /// Values in root's com.apple.smartcharging.topoffprotection domain.
    public var featureState: Int?
    public var limitValue: Int?
    public var tempDisabledUntil: Date?
    /// What PowerUIAgent answers over XPC; nil when it could not be asked.
    public var agentEnabled: Bool?
    public var agentLimit: Int?

    public init(featureState: Int? = nil, limitValue: Int? = nil, tempDisabledUntil: Date? = nil, agentEnabled: Bool? = nil, agentLimit: Int? = nil) {
        self.featureState = featureState
        self.limitValue = limitValue
        self.tempDisabledUntil = tempDisabledUntil
        self.agentEnabled = agentEnabled
        self.agentLimit = agentLimit
    }

    /// The limit macOS is enforcing according to its stored preferences.
    public var storedLimit: Int {
        guard featureState == 1, let limitValue else { return 100 }
        return limitValue
    }
}

public struct ControllerStatus: Codable, Equatable, Sendable {
    public var reading: BatteryReading?
    public var settings: ChargeSettings
    public var state: ChargeState
    /// The limit Soglia is asking macOS to hold right now: the user's limit,
    /// the current level while charging pauses for heat, or 100 for a top up.
    public var targetLimit: Int
    public var native: NativeLimitStatus
    public var adapterCut: Bool
    public var topUpActive: Bool
    public var heatPaused: Bool
    /// Times Soglia had to put the limit back since it started.
    public var restoredCount: Int
    public var version: String
    public var lastError: String?

    public init(
        reading: BatteryReading?, settings: ChargeSettings, state: ChargeState, targetLimit: Int,
        native: NativeLimitStatus, adapterCut: Bool, topUpActive: Bool, heatPaused: Bool,
        restoredCount: Int, version: String, lastError: String?
    ) {
        self.reading = reading
        self.settings = settings
        self.state = state
        self.targetLimit = targetLimit
        self.native = native
        self.adapterCut = adapterCut
        self.topUpActive = topUpActive
        self.heatPaused = heatPaused
        self.restoredCount = restoredCount
        self.version = version
        self.lastError = lastError
    }
}

/// One minute of battery history.
public struct HistorySample: Codable, Equatable, Sendable {
    public var time: Date
    public var percent: Int
    public var state: ChargeState
    public var temperature: Double?
    public var power: Double

    public init(time: Date, percent: Int, state: ChargeState, temperature: Double?, power: Double) {
        self.time = time
        self.percent = percent
        self.state = state
        self.temperature = temperature
        self.power = power
    }
}

/// Battery wear recorded once a day.
public struct HealthSnapshot: Codable, Equatable, Sendable {
    /// Local calendar day, yyyy-MM-dd.
    public var day: String
    public var cycleCount: Int
    public var nominalCapacity: Int
    public var designCapacity: Int

    public init(day: String, cycleCount: Int, nominalCapacity: Int, designCapacity: Int) {
        self.day = day
        self.cycleCount = cycleCount
        self.nominalCapacity = nominalCapacity
        self.designCapacity = designCapacity
    }
}

public extension Array where Element == HealthSnapshot {
    /// Day the current cycle count was first recorded. Nil when the count never
    /// changed since Soglia started recording, because the real date is unknown.
    var lastCycleDay: String? {
        guard let current = last?.cycleCount else { return nil }
        guard let index = lastIndex(where: { $0.cycleCount != current }) else { return nil }
        return self[index + 1].day
    }
}

public struct HistoryPayload: Codable, Sendable {
    public var samples: [HistorySample]
    public var health: [HealthSnapshot]

    public init(samples: [HistorySample], health: [HealthSnapshot]) {
        self.samples = samples
        self.health = health
    }
}

public struct ControllerEvent: Codable, Equatable, Sendable, Identifiable {
    public enum Kind: String, Codable, Sendable {
        case started
        case settingsChanged
        case limitRestored
        case dischargeStarted
        case dischargeFinished
        case heatPaused
        case heatResumed
        case topUpStarted
        case topUpFinished
        case sleepGuard
        case failure
    }

    public var id: UUID
    public var time: Date
    public var kind: Kind
    /// User-facing description, in the product's language.
    public var message: String

    public init(id: UUID = UUID(), time: Date = Date(), kind: Kind, message: String) {
        self.id = id
        self.time = time
        self.kind = kind
        self.message = message
    }
}

public struct TopUpRequest: Codable, Sendable {
    public var active: Bool

    public init(active: Bool) {
        self.active = active
    }
}

public struct HistoryRequest: Codable, Sendable {
    public var hours: Int

    public init(hours: Int) {
        self.hours = hours
    }
}

public struct Diagnostics: Codable, Sendable {
    public struct Entry: Codable, Sendable, Identifiable {
        public var id: String { name }
        public var name: String
        public var value: String

        public init(name: String, value: String) {
            self.name = name
            self.value = value
        }
    }

    public var entries: [Entry]

    public init(entries: [Entry]) {
        self.entries = entries
    }
}
