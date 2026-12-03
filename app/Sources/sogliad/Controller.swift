import Foundation
import SogliaKit

/// The control loop: reads the battery, asks ChargePolicy what to do and keeps
/// the macOS limit and the adapter in line with the answer. All state lives on
/// one serial queue; the socket server and the power callbacks go through it.
final class Controller: @unchecked Sendable {
    private static let tickInterval: TimeInterval = 20
    /// A limit macOS keeps resetting is rewritten at most this often.
    private static let rewriteInterval: TimeInterval = 60
    private static let sampleInterval: TimeInterval = 60
    private static let historyRetention: TimeInterval = 7 * 24 * 3600
    private static let eventLimit = 200
    private static let healthLimit = 1100

    let version: String
    private let store: Store
    private let queue = DispatchQueue(label: "app.soglia.controller")
    private let startedAt = Date()
    private var timer: DispatchSourceTimer?

    private var settings: ChargeSettings
    private var reading: BatteryReading?
    private var native = NativeLimitStatus()
    private var decision: ControlDecision?
    private var adapterCut = false
    private var heatPaused = false
    private var topUpStartedAt: Date?
    private var restoredCount = 0
    private var lastError: String?
    private var lastWrittenLimit: Int?
    private var lastWrite: Date?
    private var lastAnnounce: Date?
    private var lastSample: Date?
    private var lastCompaction = Date()
    private var samples: [HistorySample]
    private var health: [HealthSnapshot]
    private var events: [ControllerEvent]

    init(store: Store) {
        self.store = store
        version = store.version
        settings = store.loadSettings()?.clamped ?? .default
        samples = store.loadHistory(since: Date().addingTimeInterval(-Self.historyRetention))
        health = store.loadHealth()
        events = store.loadEvents()
        topUpStartedAt = store.loadTopUpStart()
        try? store.replaceHistory(with: samples)
    }

    func start() {
        queue.async { [self] in
            record(.started, "Soglia \(version) avviata, limite \(Wording.percent(settings.limit, after: "al"))")
            if topUpStartedAt != nil {
                record(.topUpStarted, "Ricarica al 100% ancora attiva dopo il riavvio")
            }
            tick()
            let timer = DispatchSource.makeTimerSource(queue: queue)
            timer.schedule(deadline: .now() + Self.tickInterval, repeating: Self.tickInterval, leeway: .seconds(2))
            timer.setEventHandler { [weak self] in self?.tick() }
            timer.resume()
            self.timer = timer
        }
    }

    /// Runs a tick now, for wake and power source changes.
    func refresh() {
        queue.async { [self] in tick() }
    }

    /// A Mac asleep with the adapter cut would keep draining the battery, so
    /// the adapter goes back before sleep; the next tick after wake decides
    /// again.
    func prepareForSleep() {
        queue.sync {
            guard adapterCut else { return }
            if SMC.setAdapterCut(false) {
                adapterCut = false
                record(.sleepGuard, "Stop: alimentatore ricollegato, la scarica riprende al risveglio")
            }
        }
    }

    /// The macOS limit stays in place without the daemon; only the adapter
    /// must not stay cut.
    func shutdown() {
        queue.sync {
            timer?.cancel()
            if adapterCut || SMC.isAdapterCut() == true {
                _ = SMC.setAdapterCut(false)
                adapterCut = false
            }
        }
    }

    // MARK: - Requests

    func status() -> ControllerStatus {
        queue.sync { makeStatus() }
    }

    func history(hours: Int) -> HistoryPayload {
        queue.sync {
            let start = Date().addingTimeInterval(-TimeInterval(min(max(hours, 1), 24 * 7)) * 3600)
            return HistoryPayload(samples: samples.filter { $0.time >= start }, health: health)
        }
    }

    func recentEvents() -> [ControllerEvent] {
        queue.sync { events.reversed() }
    }

    func update(_ requested: ChargeSettings) throws -> ControllerStatus {
        try queue.sync {
            let new = requested.clamped
            guard new != settings else { return makeStatus() }
            let changes = describeChanges(from: settings, to: new)
            try store.save(new)
            settings = new
            record(.settingsChanged, changes)
            tick()
            return makeStatus()
        }
    }

    func setTopUp(_ active: Bool) -> ControllerStatus {
        queue.sync {
            if active, topUpStartedAt == nil {
                setTopUpStart(Date())
                record(.topUpStarted, "Ricarica al 100% richiesta: il limite \(Wording.percent(settings.limit, after: "del")) torna quando stacchi l'alimentatore o tra 24 ore")
            } else if !active, topUpStartedAt != nil {
                setTopUpStart(nil)
                record(.topUpFinished, "Ricarica al 100% annullata, limite di nuovo \(Wording.percent(settings.limit, after: "al"))")
            }
            tick()
            return makeStatus()
        }
    }

    func diagnostics() -> Diagnostics {
        queue.sync {
            let native = NativeLimit.read()
            let os = ProcessInfo.processInfo.operatingSystemVersion
            var entries: [Diagnostics.Entry] = [
                .init(name: "sogliad", value: version),
                .init(name: "macOS", value: "\(os.majorVersion).\(os.minorVersion).\(os.patchVersion)"),
                .init(name: "PowerUIAgent", value: FileManager.default.fileExists(atPath: NativeLimit.agentPath) ? "presente" : "assente"),
                .init(name: "MCLFeatureState", value: native.featureState.map(String.init) ?? "assente"),
                .init(name: "mclLimitValue", value: native.limitValue.map(String.init) ?? "assente"),
                .init(name: "MCLTempDisabledUntilDate", value: native.tempDisabledUntil.map { $0.formatted(.dateTime.day().month(.abbreviated).hour().minute().locale(Wording.italian)) } ?? "assente"),
                .init(name: "PowerUIAgent risponde", value: agentDescription(native)),
                .init(name: "SMC CHIE", value: SMC.rawAdapterKey()),
                .init(name: "SMC TB0T", value: SMC.batteryTemperature().map(Wording.temperature) ?? "non leggibile"),
                .init(name: "Ripristini del limite", value: "\(restoredCount) dall'avvio"),
                .init(name: "Ultima scrittura del limite", value: lastWrite.map { $0.formatted(.dateTime.hour().minute().second().locale(Wording.italian)) } ?? "nessuna"),
                .init(name: "Demone avviato", value: startedAt.formatted(.dateTime.day().month(.abbreviated).year().hour().minute().second().locale(Wording.italian))),
                .init(name: "Campioni in memoria", value: "\(samples.count)"),
            ]
            if let lastError {
                entries.append(.init(name: "Ultimo errore", value: lastError))
            }
            return Diagnostics(entries: entries)
        }
    }

    // MARK: - Control loop

    private func tick() {
        guard let reading = Battery.read() else {
            fail("Batteria non leggibile dal registro IOKit")
            return
        }
        self.reading = reading
        let now = Date()

        if let actual = SMC.isAdapterCut() {
            adapterCut = actual
        }
        if let start = topUpStartedAt, TopUpPolicy.isFinished(startedAt: start, now: now, reading: reading) {
            setTopUpStart(nil)
            record(.topUpFinished, "Ricarica al 100% conclusa, limite di nuovo \(Wording.percent(settings.limit, after: "al"))")
        }

        let previous = decision
        let decision = ChargePolicy.decide(ControlInput(
            reading: reading, settings: settings, topUpActive: topUpStartedAt != nil,
            heatPaused: heatPaused, adapterCut: adapterCut
        ))
        self.decision = decision
        heatPaused = decision.heatPaused

        applyAdapter(decision.cutAdapter, reading: reading)
        applyNativeLimit(decision.nativeLimit, now: now)
        recordHeatChanges(from: previous, to: decision, reading: reading)
        recordSample(reading, state: decision.state, now: now)
        recordHealth(reading, now: now)
    }

    private func applyAdapter(_ cut: Bool, reading: BatteryReading) {
        guard cut != adapterCut else { return }
        guard SMC.setAdapterCut(cut) else {
            fail("Alimentatore non modificabile: scrittura SMC CHIE rifiutata")
            return
        }
        adapterCut = cut
        if cut {
            record(.dischargeStarted, "Batteria \(Wording.percent(reading.percent, after: "al")): alimentatore staccato, scarica fino \(Wording.percent(settings.limit, after: "al"))")
        } else {
            record(.dischargeFinished, "Batteria \(Wording.percent(reading.percent, after: "al")): alimentatore ricollegato")
        }
    }

    private func applyNativeLimit(_ target: Int, now: Date) {
        native = NativeLimit.read()
        let stored = native.storedLimit
        let temporarilyOff = target < 100 && (native.tempDisabledUntil.map { $0 > now } ?? false)

        if native.featureState == 1 && stored == target && !temporarilyOff {
            lastWrittenLimit = target
            reannounceIfIgnored(target, now: now)
            return
        }

        let reassert = lastWrittenLimit == target
        if reassert, let lastWrite, now.timeIntervalSince(lastWrite) < Self.rewriteInterval {
            return
        }
        guard NativeLimit.write(limit: target) else {
            fail("Limite di macOS non salvato nelle preferenze di sistema")
            return
        }
        let firstWrite = lastWrittenLimit == nil
        lastWrite = now
        lastWrittenLimit = target
        native = NativeLimit.read()

        if reassert || firstWrite {
            restoredCount += 1
            let was = temporarilyOff ? "sospeso" : Wording.percent(stored, after: "al")
            let when = firstWrite ? "All'avvio il limite di macOS era" : "macOS aveva riportato il limite"
            record(.limitRestored, "\(when) \(was): rimesso \(Wording.percent(target, after: "al"))")
        }
    }

    /// When the preferences are right but the agent still reports something
    /// else, it may have missed the notification; posting it again is cheap.
    private func reannounceIfIgnored(_ target: Int, now: Date) {
        guard let agentLimit = native.agentLimit,
              agentLimit != target || native.agentEnabled == false else { return }
        if let lastAnnounce, now.timeIntervalSince(lastAnnounce) < Self.rewriteInterval { return }
        NativeLimit.announce()
        lastAnnounce = now
    }

    private func recordHeatChanges(from previous: ControlDecision?, to decision: ControlDecision, reading: BatteryReading) {
        let temperature = reading.temperature.map(Wording.temperature) ?? "?"
        let wasPausing = previous?.state == .heatPaused
        if decision.state == .heatPaused && !wasPausing {
            record(.heatPaused, "Batteria a \(temperature): ricarica in pausa \(Wording.percent(reading.percent, after: "al"))")
        } else if wasPausing && !decision.heatPaused {
            record(.heatResumed, "Batteria scesa a \(temperature): ricarica ripresa")
        }
    }

    private func recordSample(_ reading: BatteryReading, state: ChargeState, now: Date) {
        if let lastSample, now.timeIntervalSince(lastSample) < Self.sampleInterval - 2 { return }
        lastSample = now
        let sample = HistorySample(time: now, percent: reading.percent, state: state, temperature: reading.temperature, power: reading.power)
        samples.append(sample)
        try? store.append(sample)

        let cutoff = now.addingTimeInterval(-Self.historyRetention)
        if let first = samples.first, first.time < cutoff {
            samples.removeAll { $0.time < cutoff }
        }
        if now.timeIntervalSince(lastCompaction) > 24 * 3600 {
            lastCompaction = now
            try? store.replaceHistory(with: samples)
        }
    }

    private func recordHealth(_ reading: BatteryReading, now: Date) {
        let day = now.formatted(Date.ISO8601FormatStyle(timeZone: .current).year().month().day())
        guard health.last?.day != day, reading.nominalCapacity > 0 else { return }
        health.append(HealthSnapshot(day: day, cycleCount: reading.cycleCount, nominalCapacity: reading.nominalCapacity, designCapacity: reading.designCapacity))
        if health.count > Self.healthLimit {
            health.removeFirst(health.count - Self.healthLimit)
        }
        try? store.save(health: health)
    }

    // MARK: - Helpers

    private func setTopUpStart(_ start: Date?) {
        topUpStartedAt = start
        do {
            try store.save(topUpStart: start)
        } catch {
            fail("Ricarica al 100% non salvata su disco: un riavvio la annulla")
        }
    }

    private func makeStatus() -> ControllerStatus {
        ControllerStatus(
            reading: reading, settings: settings, state: decision?.state ?? .holding,
            targetLimit: decision?.nativeLimit ?? settings.limit, native: native, adapterCut: adapterCut,
            topUpActive: topUpStartedAt != nil, heatPaused: decision?.state == .heatPaused,
            restoredCount: restoredCount, version: version, lastError: lastError
        )
    }

    private func record(_ kind: ControllerEvent.Kind, _ message: String) {
        events.append(ControllerEvent(kind: kind, message: message))
        if events.count > Self.eventLimit {
            events.removeFirst(events.count - Self.eventLimit)
        }
        try? store.save(events: events)
        writeLog(message)
    }

    private func fail(_ message: String) {
        if lastError != message {
            record(.failure, message)
        }
        lastError = message
    }

    private func describeChanges(from old: ChargeSettings, to new: ChargeSettings) -> String {
        var parts: [String] = []
        if old.limit != new.limit {
            parts.append(new.limit >= 100 ? "Limite tolto" : "Limite \(Wording.percent(new.limit, after: "al"))")
        }
        if old.dischargeToLimit != new.dischargeToLimit {
            parts.append(new.dischargeToLimit ? "scarica fino al limite attiva" : "scarica fino al limite spenta")
        }
        if old.heatProtection != new.heatProtection || old.maxTemperature != new.maxTemperature {
            parts.append(new.heatProtection ? "pausa per il calore sopra i \(new.maxTemperature) °C" : "pausa per il calore spenta")
        }
        guard let first = parts.first else { return "Impostazioni salvate" }
        return ([first.prefix(1).uppercased() + first.dropFirst()] + parts.dropFirst()).joined(separator: ", ")
    }

    private func agentDescription(_ native: NativeLimitStatus) -> String {
        guard let enabled = native.agentEnabled else { return "non risponde" }
        return enabled ? "limite attivo, \(native.agentLimit ?? 0)%" : "limite spento"
    }
}

func writeLog(_ message: String) {
    let line = "\(Date().formatted(.iso8601)) \(message)\n"
    FileHandle.standardError.write(Data(line.utf8))
}
