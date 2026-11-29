import Foundation
import SogliaKit
import Testing

private func input(
    percent: Int, charging: Bool = false, plugged: Bool = true, temperature: Double? = 30,
    limit: Int = 50, discharge: Bool = true, heat: Bool = true, maxTemperature: Int = 35,
    topUp: Bool = false, heatPaused: Bool = false, adapterCut: Bool = false
) -> ControlInput {
    ControlInput(
        reading: BatteryReading(percent: percent, isCharging: charging, externalConnected: plugged, temperature: temperature),
        settings: ChargeSettings(limit: limit, dischargeToLimit: discharge, heatProtection: heat, maxTemperature: maxTemperature),
        topUpActive: topUp,
        heatPaused: heatPaused,
        adapterCut: adapterCut
    )
}

@Suite("Charge limit")
struct ChargeLimitTests {
    @Test func holdsTheUserLimit() {
        let decision = ChargePolicy.decide(input(percent: 50))
        #expect(decision.nativeLimit == 50)
        #expect(decision.cutAdapter == false)
        #expect(decision.state == .holding)
    }

    @Test func chargesBelowTheLimit() {
        let decision = ChargePolicy.decide(input(percent: 40, charging: true))
        #expect(decision.nativeLimit == 50)
        #expect(decision.state == .charging)
    }

    @Test func clampsOutOfRangeLimits() {
        #expect(ChargePolicy.decide(input(percent: 15, limit: 5)).nativeLimit == 20)
        #expect(ChargePolicy.decide(input(percent: 50, limit: 120)).nativeLimit == 100)
    }

    @Test func reportsBatteryPowerWhenUnplugged() {
        let decision = ChargePolicy.decide(input(percent: 45, plugged: false))
        #expect(decision.state == .onBattery)
        #expect(decision.nativeLimit == 50)
    }
}

@Suite("Discharge to the limit")
struct DischargeTests {
    @Test func startsOnlyPastTheMargin() {
        #expect(ChargePolicy.decide(input(percent: 51)).cutAdapter == false)
        #expect(ChargePolicy.decide(input(percent: 52)).cutAdapter == true)
    }

    @Test func startsOnlyWithTheAdapterConnected() {
        #expect(ChargePolicy.decide(input(percent: 80, plugged: false)).cutAdapter == false)
    }

    @Test func continuesUntilTheLimitOnceStarted() {
        #expect(ChargePolicy.decide(input(percent: 51, plugged: false, adapterCut: true)).cutAdapter == true)
        let atLimit = ChargePolicy.decide(input(percent: 50, plugged: false, adapterCut: true))
        #expect(atLimit.cutAdapter == false)
    }

    @Test func neverCutsAtOrBelowTheFloor() {
        let decision = ChargePolicy.decide(input(percent: 15, limit: 20, adapterCut: true))
        #expect(decision.cutAdapter == false)
    }

    @Test func staysOffWhenDisabledOrToppingUp() {
        #expect(ChargePolicy.decide(input(percent: 90, discharge: false)).cutAdapter == false)
        #expect(ChargePolicy.decide(input(percent: 90, topUp: true, adapterCut: true)).cutAdapter == false)
        #expect(ChargePolicy.decide(input(percent: 100, limit: 100, adapterCut: true)).cutAdapter == false)
    }

    @Test func reportsDischargingWhileTheAdapterIsCut() {
        let decision = ChargePolicy.decide(input(percent: 80, plugged: false, adapterCut: true))
        #expect(decision.state == .discharging)
    }
}

@Suite("Heat protection")
struct HeatTests {
    @Test func pausesAtTheThresholdHoldingTheCurrentLevel() {
        let decision = ChargePolicy.decide(input(percent: 42, charging: true, temperature: 35))
        #expect(decision.heatPaused)
        #expect(decision.nativeLimit == 42)
        #expect(decision.state == .heatPaused)
    }

    @Test func resumesOnlyBelowTheMargin() {
        #expect(ChargePolicy.decide(input(percent: 42, temperature: 33.5, heatPaused: true)).heatPaused)
        #expect(ChargePolicy.decide(input(percent: 42, temperature: 33, heatPaused: true)).heatPaused == false)
    }

    @Test func neverRaisesTheLimit() {
        let decision = ChargePolicy.decide(input(percent: 70, temperature: 40))
        #expect(decision.nativeLimit == 50)
    }

    @Test func holdingWhileHotIsNotAPause() {
        let decision = ChargePolicy.decide(input(percent: 50, temperature: 40))
        #expect(decision.heatPaused)
        #expect(decision.state == .holding)
        #expect(decision.nativeLimit == 50)
    }

    @Test func ignoresAMissingSensorOrDisabledProtection() {
        #expect(ChargePolicy.decide(input(percent: 42, temperature: nil)).heatPaused == false)
        #expect(ChargePolicy.decide(input(percent: 42, temperature: 40, heat: false)).heatPaused == false)
    }

    @Test func overridesATopUp() {
        let decision = ChargePolicy.decide(input(percent: 90, temperature: 38, topUp: true))
        #expect(decision.nativeLimit == 90)
        #expect(decision.state == .heatPaused)
    }
}

@Suite("Top up")
struct TopUpTests {
    @Test func liftsTheLimitTo100() {
        let decision = ChargePolicy.decide(input(percent: 60, charging: true, topUp: true))
        #expect(decision.nativeLimit == 100)
        #expect(decision.state == .toppingUp)
    }

    @Test func endsWhenUnpluggedFullOrAfterADay() {
        let start = Date(timeIntervalSince1970: 0)
        let full = BatteryReading(percent: 98, isCharging: false, externalConnected: false)
        let unpluggedEarly = BatteryReading(percent: 70, isCharging: false, externalConnected: false)
        let plugged = BatteryReading(percent: 100, isCharging: false, externalConnected: true)
        #expect(TopUpPolicy.isFinished(startedAt: start, now: start.addingTimeInterval(60), reading: full))
        #expect(TopUpPolicy.isFinished(startedAt: start, now: start.addingTimeInterval(60), reading: unpluggedEarly) == false)
        #expect(TopUpPolicy.isFinished(startedAt: start, now: start.addingTimeInterval(3600), reading: plugged) == false)
        #expect(TopUpPolicy.isFinished(startedAt: start, now: start.addingTimeInterval(TopUpPolicy.maximumDuration), reading: plugged))
    }
}

@Suite("Settings")
struct SettingsTests {
    @Test func decodesOlderFilesWithDefaults() throws {
        let data = Data(#"{"limit": 60}"#.utf8)
        let settings = try JSONDecoder().decode(ChargeSettings.self, from: data)
        #expect(settings == ChargeSettings(limit: 60))
    }
}
