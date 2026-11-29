import AppKit
import Charts
import SogliaKit
import SwiftUI

/// Transient state of the settings window. Kept in an observable object
/// rather than @State, whose macro needs a plugin the Command Line Tools lack.
@MainActor
@Observable
final class SettingsUIState {
    var dragLimit: Int?
    var copied = false
}

enum SettingsPane: String, CaseIterable, Identifiable {
    case charge
    case battery
    case events
    case diagnostics

    var id: String { rawValue }

    var title: String {
        switch self {
        case .charge: "Carica"
        case .battery: "Batteria"
        case .events: "Eventi"
        case .diagnostics: "Diagnostica"
        }
    }

    var symbol: String {
        switch self {
        case .charge: "bolt.batteryblock"
        case .battery: "heart.text.square"
        case .events: "clock.arrow.circlepath"
        case .diagnostics: "stethoscope"
        }
    }
}

/// The settings window: the limit and how it is enforced, the battery's
/// state and wear, what sogliad did and why, and its diagnostics.
struct SettingsView: View {
    @Bindable var model: AppModel
    @Bindable var ui: SettingsUIState
    @AppStorage("settingsPane") private var pane: SettingsPane = .charge

    var body: some View {
        HStack(spacing: 0) {
            Sidebar(model: model, pane: $pane)
                .frame(width: 230)
            Divider()
            detail
        }
        .frame(minWidth: 780, minHeight: 560)
        .background(Color(nsColor: .windowBackgroundColor))
    }

    private var detail: some View {
        Group {
            if let error = model.daemonError {
                EmptyState(
                    symbol: "bolt.slash",
                    title: "sogliad non raggiungibile",
                    text: "\(error)\n\nSenza il demone il limite di macOS resta attivo, ma Soglia non può cambiarlo né scaricare la batteria. Installa o aggiorna con scripts/update.sh."
                )
            } else if let status = model.status {
                switch pane {
                case .charge: ChargePane(model: model, ui: ui, status: status)
                case .battery: BatteryPane(model: model, status: status)
                case .events: EventsPane(events: model.events)
                case .diagnostics: DiagnosticsPane(model: model, ui: ui, status: status)
                }
            } else {
                ProgressView().controlSize(.small)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

// MARK: - Sidebar

private struct Sidebar: View {
    let model: AppModel
    @Binding var pane: SettingsPane

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("Soglia")
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(.secondary)
                .padding(.horizontal, 10)
                .padding(.top, 40)
                .padding(.bottom, 4)
            ForEach(SettingsPane.allCases) { item in
                let selected = item == pane
                Button { pane = item } label: { row(item, selected: selected) }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(selected ? .isSelected : [])
            }
            Spacer()
            HStack(spacing: 8) {
                Circle().fill(model.daemonError == nil ? Color.green : Color.red).frame(width: 8, height: 8)
                VStack(alignment: .leading, spacing: 1) {
                    Text(model.daemonError == nil ? "sogliad attivo" : "sogliad non raggiungibile")
                        .font(.system(size: 11, weight: .medium))
                    Text(versionLine)
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                }
            }
            .padding(.horizontal, 10)
            .padding(.bottom, 14)
        }
        .padding(.horizontal, 6)
        .background(Color(nsColor: .underPageBackgroundColor).opacity(0.6))
    }

    private func row(_ item: SettingsPane, selected: Bool) -> some View {
        HStack(spacing: 10) {
            Image(systemName: item.symbol)
                .font(.system(size: 13))
                .foregroundStyle(selected ? Color.accentColor : .secondary)
                .frame(width: 18)
            VStack(alignment: .leading, spacing: 1) {
                Text(item.title).font(.system(size: 13, weight: .semibold))
                Text(subtitle(item)).font(.system(size: 11)).foregroundStyle(.secondary).lineLimit(1)
            }
            Spacer()
            if item == .diagnostics, model.status?.lastError != nil {
                Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
                    .accessibilityLabel("Da controllare")
            }
        }
        .padding(8)
        .background(RoundedRectangle(cornerRadius: 8).fill(selected ? Color.accentColor.opacity(0.15) : .clear))
        .contentShape(Rectangle())
        .contentShape(.focusEffect, RoundedRectangle(cornerRadius: 8))
    }

    private var versionLine: String {
        guard let status = model.status, model.versionMismatch else { return "Soglia \(AppVersion.short)" }
        return "demone \(status.version), aggiorna"
    }

    private func subtitle(_ item: SettingsPane) -> String {
        guard let status = model.status else { return "" }
        switch item {
        case .charge:
            return "Limite \(Labels.limit(status.settings.limit)) · \(status.state.title)"
        case .battery:
            guard let reading = status.reading else { return "non leggibile" }
            return [reading.health.map { "Capacità \(Wording.percent($0))" }, "\(reading.cycleCount) cicli"]
                .compactMap { $0 }.joined(separator: " · ")
        case .events:
            let today = model.events.filter { Calendar.current.isDateInToday($0.time) }.count
            return today == 0 ? "Niente di nuovo oggi" : today == 1 ? "1 evento oggi" : "\(today) eventi oggi"
        case .diagnostics:
            return status.lastError == nil ? "Tutto in ordine" : "C'è un problema"
        }
    }
}

// MARK: - Charge

private struct ChargePane: View {
    @Bindable var model: AppModel
    @Bindable var ui: SettingsUIState
    let status: ControllerStatus

    private static let presets = [50, 60, 70, 80, 90, 100]

    var body: some View {
        Pane(title: "Carica", busy: model.busy) {
            VStack(alignment: .leading, spacing: 14) {
                HStack(alignment: .firstTextBaseline, spacing: 12) {
                    Text(status.reading.map { "\($0.percent)%" } ?? "n/d")
                        .font(.system(size: 44, weight: .semibold, design: .rounded).monospacedDigit())
                        .contentTransition(.numericText(value: Double(status.reading?.percent ?? 0)))
                    Label(status.state.title, systemImage: Labels.symbol(status.state))
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(Labels.color(status.state))
                    Spacer()
                    Text(Labels.power(status))
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.trailing)
                }
                ThresholdBar(percent: status.reading?.percent, limit: status.settings.limit, state: status.state, dragLimit: $ui.dragLimit) { limit in
                    model.setLimit(limit)
                }
                Text(Labels.explanation(status))
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            if let error = model.actionError {
                Warning(text: error)
            }
            if let error = status.lastError {
                Warning(text: error)
            }

            ConfigSection(title: "Limite di carica") {
                Picker("Limite", selection: limitBinding) {
                    ForEach(Self.presets, id: \.self) { value in
                        Text(value >= 100 ? "Nessuno" : "\(value)%").tag(value)
                    }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                Note("Trascina il segno sulla barra per un valore diverso, a passi di 5. Il limite lo applica macOS stesso: tiene anche a Mac spento o in stop, e se Soglia si chiude.")
            }

            ConfigSection(title: "Sopra il limite") {
                Toggle("Scarica fino al limite", isOn: binding(\.dischargeToLimit))
                Note("Se la batteria è oltre \(status.settings.limit >= 100 ? "il limite" : Wording.percent(status.settings.limit, after: "il")) con l'alimentatore collegato, Soglia lo stacca via software finché non ci scende. Prima dello stop lo riattacca, così il Mac non si scarica mentre dorme.")
            }

            ConfigSection(title: "Calore") {
                Toggle("Ferma la ricarica quando la batteria è calda", isOn: binding(\.heatProtection))
                HStack {
                    Stepper(value: binding(\.maxTemperature), in: ChargeSettings.temperatureRange) {
                        Text("Oltre \(status.settings.maxTemperature) °C")
                            .monospacedDigit()
                    }
                    .disabled(!status.settings.heatProtection)
                    Spacer()
                    if let temperature = status.reading?.temperature {
                        Text("Ora \(Wording.temperature(temperature))")
                            .foregroundStyle(temperature >= Double(status.settings.maxTemperature) ? Color.orange : .secondary)
                            .monospacedDigit()
                    }
                }
                Note("La ricarica riprende quando la batteria scende di 2 °C sotto la soglia. Il calore consuma la batteria più dei cicli.")
            }

            ConfigSection(title: "Ricarica completa") {
                HStack(spacing: 12) {
                    Button(status.topUpActive ? "Annulla ricarica al 100%" : "Carica al 100% ora") {
                        model.setTopUp(!status.topUpActive)
                    }
                    .disabled(status.settings.limit >= 100 && !status.topUpActive)
                    if status.topUpActive {
                        Label("In corso", systemImage: "battery.100percent.bolt")
                            .foregroundStyle(.green)
                    }
                }
                Note("Per un viaggio o una giornata lontano dalla presa. Vale una volta: il limite torna da solo quando stacchi l'alimentatore sopra il 95%, o dopo 24 ore.")
            }

            ConfigSection(title: "Barra dei menu") {
                Toggle("Mostra la percentuale accanto all'icona", isOn: $model.showPercent)
                Toggle("Apri Soglia al login", isOn: Binding(get: { model.opensAtLogin }, set: { model.setOpensAtLogin($0) }))
            }
        }
    }

    private var limitBinding: Binding<Int> {
        Binding(get: { status.settings.limit }, set: { model.setLimit($0) })
    }

    private func binding<Value>(_ keyPath: WritableKeyPath<ChargeSettings, Value>) -> Binding<Value> {
        Binding(
            get: { status.settings[keyPath: keyPath] },
            set: { value in model.change { $0[keyPath: keyPath] = value } }
        )
    }
}

// MARK: - Battery

private struct BatteryPane: View {
    @Bindable var model: AppModel
    let status: ControllerStatus

    var body: some View {
        Pane(title: "Batteria", busy: false) {
            if let reading = status.reading {
                ConfigSection(title: "Adesso") {
                    InfoRow(label: "Carica", value: "\(reading.percent)% · \(status.state.title)")
                    InfoRow(label: "Alimentatore", value: adapter(reading))
                    InfoRow(label: "Potenza", value: power(reading))
                    if let temperature = reading.temperature {
                        InfoRow(label: "Temperatura", value: Wording.temperature(temperature))
                    }
                    if let minutes = reading.timeRemaining, minutes > 0 {
                        InfoRow(label: reading.isCharging ? "Piena tra" : "Autonomia", value: Wording.duration(minutes: minutes))
                    }
                }

                ConfigSection(title: "Salute") {
                    if let health = reading.health {
                        InfoRow(label: "Capacità massima", value: Wording.percent(health))
                    }
                    InfoRow(label: "Cicli", value: "\(reading.cycleCount)")
                    if reading.designCapacity > 0 {
                        InfoRow(label: "Capacità", value: "\(reading.nominalCapacity.formatted()) mAh su \(reading.designCapacity.formatted()) di fabbrica")
                    }
                    if reading.voltage > 0 {
                        InfoRow(label: "Tensione", value: (Double(reading.voltage) / 1000).formatted(.number.precision(.fractionLength(2))) + " V")
                    }
                    if let pace = cyclePace {
                        InfoRow(label: "Ritmo", value: pace)
                    }
                }
            }

            ConfigSection(title: "Carica nel tempo") {
                HStack {
                    Picker("Periodo", selection: $model.historyHours) {
                        Text("24 ore").tag(24)
                        Text("7 giorni").tag(24 * 7)
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                    .frame(width: 180)
                    Spacer()
                }
                let samples = model.history?.samples ?? []
                if samples.count < 2 {
                    Note("Lo storico si riempie da solo: Soglia registra la carica una volta al minuto e la tiene per 7 giorni.")
                        .frame(maxWidth: .infinity, minHeight: 120)
                } else {
                    ChargeChart(samples: samples, limit: status.settings.limit, hours: model.historyHours)
                        .frame(height: 180)
                }
            }

            ConfigSection(title: "Usura") {
                let health = model.history?.health ?? []
                if health.count < 2 {
                    Note("Soglia annota capacità e cicli una volta al giorno: la curva compare dal secondo giorno.")
                        .frame(maxWidth: .infinity, minHeight: 60)
                } else {
                    HealthChart(snapshots: health)
                        .frame(height: 150)
                }
            }
        }
    }

    private var cyclePace: String? {
        guard let health = model.history?.health, let first = health.first, let last = health.last,
              let start = HealthChart.date(first.day), let end = HealthChart.date(last.day) else { return nil }
        let days = Calendar.current.dateComponents([.day], from: start, to: end).day ?? 0
        guard days >= 3 else { return nil }
        let perDay = Double(last.cycleCount - first.cycleCount) / Double(days)
        return perDay.formatted(.number.precision(.fractionLength(2))) + " cicli al giorno negli ultimi \(days) giorni"
    }

    private func adapter(_ reading: BatteryReading) -> String {
        if status.adapterCut { return "staccato da Soglia per scaricare" }
        guard reading.externalConnected else { return "non collegato" }
        return reading.adapterWatts.map { "collegato, \($0) W" } ?? "collegato"
    }

    private func power(_ reading: BatteryReading) -> String {
        let watts = reading.power
        if abs(watts) < 0.1 { return "ferma" }
        return watts > 0 ? "\(Wording.watts(watts)) in entrata" : "\(Wording.watts(-watts)) in uscita"
    }
}

private struct ChargeChart: View {
    let samples: [HistorySample]
    let limit: Int
    let hours: Int

    var body: some View {
        Chart {
            ForEach(samples, id: \.time) { sample in
                AreaMark(x: .value("Ora", sample.time), y: .value("Carica", sample.percent))
                    .foregroundStyle(Color.accentColor.opacity(0.12))
                    .interpolationMethod(.monotone)
                LineMark(x: .value("Ora", sample.time), y: .value("Carica", sample.percent))
                    .foregroundStyle(Color.accentColor)
                    .lineStyle(StrokeStyle(lineWidth: 1.6))
                    .interpolationMethod(.monotone)
            }
            if limit < 100 {
                RuleMark(y: .value("Limite", limit))
                    .foregroundStyle(Color.secondary)
                    .lineStyle(StrokeStyle(lineWidth: 1, dash: [4, 3]))
                    .annotation(position: .top, alignment: .leading) {
                        Text("limite \(limit)%").font(.system(size: 10)).foregroundStyle(.secondary)
                    }
            }
        }
        .chartYScale(domain: 0...100)
        .chartYAxis {
            AxisMarks(values: [0, 25, 50, 75, 100]) { value in
                AxisGridLine()
                AxisValueLabel { Text("\(value.as(Int.self) ?? 0)%") }
            }
        }
        .chartXAxis {
            if hours > 24 {
                AxisMarks(values: .stride(by: .day)) { _ in
                    AxisGridLine()
                    AxisValueLabel(format: .dateTime.weekday(.abbreviated).day())
                }
            } else {
                AxisMarks(values: .stride(by: .hour, count: 4)) { _ in
                    AxisGridLine()
                    AxisValueLabel(format: .dateTime.hour())
                }
            }
        }
        .environment(\.locale, Locale(identifier: "it_IT"))
        .accessibilityLabel("Andamento della carica")
    }
}

private struct HealthChart: View {
    let snapshots: [HealthSnapshot]

    private static let parser: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd"
        return formatter
    }()

    static func date(_ day: String) -> Date? {
        parser.date(from: day)
    }

    private var points: [(date: Date, health: Double, cycles: Int)] {
        snapshots.compactMap { snapshot in
            guard let date = Self.date(snapshot.day), snapshot.designCapacity > 0 else { return nil }
            return (date, Double(snapshot.nominalCapacity) / Double(snapshot.designCapacity) * 100, snapshot.cycleCount)
        }
    }

    var body: some View {
        let points = points
        let lowest = points.map(\.health).min() ?? 80
        Chart {
            ForEach(points, id: \.date) { point in
                LineMark(x: .value("Giorno", point.date, unit: .day), y: .value("Capacità", point.health))
                    .foregroundStyle(Color.accentColor)
                    .symbol(.circle)
                    .symbolSize(18)
            }
        }
        .chartYScale(domain: max(0, floor(lowest) - 3)...100)
        .chartYAxis {
            AxisMarks { value in
                AxisGridLine()
                AxisValueLabel { Text("\(Int(value.as(Double.self) ?? 0))%") }
            }
        }
        .chartXAxis {
            AxisMarks(values: .automatic(desiredCount: 6)) { _ in
                AxisGridLine()
                AxisValueLabel(format: .dateTime.day().month(.abbreviated))
            }
        }
        .environment(\.locale, Locale(identifier: "it_IT"))
        .accessibilityLabel("Capacità massima nel tempo")
    }
}

// MARK: - Events

private struct EventsPane: View {
    let events: [ControllerEvent]

    var body: some View {
        if events.isEmpty {
            EmptyState(
                symbol: "clock.arrow.circlepath",
                title: "Ancora nessun evento",
                text: "Qui compare cosa fa sogliad e perché: il limite rimesso a posto, la scarica fino al limite, le pause per il calore, la ricarica completa."
            )
        } else {
            Pane(title: "Eventi", busy: false) {
                VStack(alignment: .leading, spacing: 0) {
                    ForEach(Array(events.sorted { $0.time > $1.time }.enumerated()), id: \.element.id) { index, event in
                        if index > 0 { Divider() }
                        HStack(alignment: .firstTextBaseline, spacing: 10) {
                            Image(systemName: Labels.symbol(event.kind))
                                .foregroundStyle(Labels.color(event.kind))
                                .frame(width: 18)
                            Text(event.message)
                                .font(.system(size: 12))
                                .textSelection(.enabled)
                                .fixedSize(horizontal: false, vertical: true)
                            Spacer(minLength: 12)
                            Text(event.time.formatted(.dateTime.day().month(.abbreviated).hour().minute().locale(Locale(identifier: "it_IT"))))
                                .font(.system(size: 11).monospacedDigit())
                                .foregroundStyle(.secondary)
                        }
                        .padding(.vertical, 8)
                    }
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 6)
                .background(RoundedRectangle(cornerRadius: 10).fill(Color(nsColor: .controlBackgroundColor)))
                .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(Color(nsColor: .separatorColor)))
            }
        }
    }
}

// MARK: - Diagnostics

private struct DiagnosticsPane: View {
    let model: AppModel
    let ui: SettingsUIState
    let status: ControllerStatus

    var body: some View {
        Pane(title: "Diagnostica", busy: false, accessory: {
            Button(ui.copied ? "Copiato" : "Copia tutto") { copy() }
        }) {
            if let error = status.lastError {
                Warning(text: error)
            }
            ConfigSection(title: "Limite di macOS") {
                InfoRow(label: "Richiesto", value: Labels.limit(status.targetLimit))
                InfoRow(label: "Nelle preferenze", value: Labels.limit(status.native.storedLimit))
                if let enabled = status.native.agentEnabled {
                    InfoRow(label: "PowerUIAgent", value: enabled ? "attivo, \(status.native.agentLimit.map { "\($0)%" } ?? "?")" : "disattivato")
                }
                InfoRow(label: "Rimesso a posto", value: status.restoredCount == 0 ? "mai da quando sogliad è partito" : "\(status.restoredCount) volte da quando sogliad è partito")
                Note("macOS tiene il limite da solo. Soglia controlla ogni 20 secondi che nessuno lo abbia cambiato o spento e, se serve, lo riscrive.")
            }
            ConfigSection(title: "sogliad") {
                ForEach(model.diagnostics) { entry in
                    InfoRow(label: entry.name, value: entry.value, mono: true)
                }
                if model.diagnostics.isEmpty {
                    Note("Dati non ancora caricati.")
                }
            }
        }
    }

    private func copy() {
        var lines = ["Soglia \(AppVersion.short), demone \(status.version)"]
        lines += model.diagnostics.map { "\($0.name): \($0.value)" }
        if let error = status.lastError { lines.append("Errore: \(error)") }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(lines.joined(separator: "\n"), forType: .string)
        ui.copied = true
        Task { @MainActor in
            try? await Task.sleep(for: .seconds(2))
            ui.copied = false
        }
    }
}

// MARK: - Building blocks

private struct Pane<Content: View, Accessory: View>: View {
    let title: String
    let busy: Bool
    @ViewBuilder let accessory: Accessory
    @ViewBuilder let content: Content

    init(title: String, busy: Bool, @ViewBuilder accessory: () -> Accessory = { EmptyView() }, @ViewBuilder content: () -> Content) {
        self.title = title
        self.busy = busy
        self.accessory = accessory()
        self.content = content()
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 22) {
                HStack(alignment: .firstTextBaseline) {
                    Text(title).font(.system(size: 20, weight: .semibold))
                    Spacer()
                    if busy { ProgressView().controlSize(.small) }
                    accessory
                }
                content
            }
            .padding(24)
            .padding(.top, 16)
            .frame(maxWidth: 720, alignment: .leading)
            .frame(maxWidth: .infinity)
        }
    }
}

private struct ConfigSection<Content: View>: View {
    let title: String
    @ViewBuilder let content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title).font(.system(size: 13, weight: .semibold))
            VStack(alignment: .leading, spacing: 8) {
                content
            }
            .font(.system(size: 12))
            .padding(14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: 10).fill(Color(nsColor: .controlBackgroundColor)))
            .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(Color(nsColor: .separatorColor)))
        }
    }
}

private struct InfoRow: View {
    let label: String
    let value: String
    var mono = false

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Text(label).foregroundStyle(.secondary).frame(width: 170, alignment: .leading)
            Text(value)
                .font(mono ? .system(size: 12, design: .monospaced) : .system(size: 12))
                .textSelection(.enabled)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}

private struct Note: View {
    let text: String

    init(_ text: String) {
        self.text = text
    }

    var body: some View {
        Text(text)
            .font(.system(size: 11))
            .foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
    }
}

private struct Warning: View {
    let text: String

    var body: some View {
        Label {
            Text(text).fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
        } icon: {
            Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
        }
        .font(.system(size: 12))
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 8).fill(Color.orange.opacity(0.08)))
    }
}

private struct EmptyState: View {
    let symbol: String
    let title: String
    let text: String

    var body: some View {
        VStack(spacing: 10) {
            Image(systemName: symbol).font(.system(size: 36)).foregroundStyle(.secondary)
            Text(title).font(.system(size: 15, weight: .semibold))
            Text(text)
                .font(.system(size: 12))
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .frame(maxWidth: 420)
                .textSelection(.enabled)
        }
        .padding(40)
    }
}
