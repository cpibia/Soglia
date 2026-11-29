import AppKit
import SogliaKit
import SwiftUI

/// User-facing wording for the app, kept in one place so the menu and the
/// settings window describe the battery the same way.
enum Labels {
    static func limit(_ limit: Int) -> String {
        limit >= 100 ? "nessun limite" : "\(limit)%"
    }

    /// "Alimentatore 96 W · 31,2 °C · piena tra 40 min", for the menu.
    static func power(_ status: ControllerStatus) -> String {
        guard let reading = status.reading else { return "Batteria non leggibile" }
        var parts: [String] = []
        if status.adapterCut {
            parts.append("Alimentatore staccato da Soglia")
        } else if reading.externalConnected {
            parts.append(reading.adapterWatts.map { "Alimentatore \($0) W" } ?? "Alimentatore collegato")
        } else {
            parts.append("A batteria")
        }
        if let minutes = reading.timeRemaining, minutes > 0 {
            if !reading.externalConnected || status.adapterCut {
                parts.append("\(Wording.duration(minutes: minutes)) rimanenti")
            } else if reading.isCharging {
                parts.append("piena tra \(Wording.duration(minutes: minutes))")
            }
        }
        if let temperature = reading.temperature {
            parts.append(Wording.temperature(temperature))
        }
        return parts.joined(separator: " · ")
    }

    /// One sentence on what is happening and why, under the threshold bar.
    static func explanation(_ status: ControllerStatus) -> String {
        let limit = status.settings.limit
        switch status.state {
        case .charging:
            return limit >= 100 ? "Si carica fino al 100%." : "Si carica fino \(Wording.percent(limit, after: "al")), poi macOS si ferma."
        case .holding:
            return limit >= 100 ? "Batteria carica." : "macOS non carica oltre \(Wording.percent(limit, after: "il")): il Mac va con l'alimentatore."
        case .discharging:
            return "Era sopra il limite: Soglia ha staccato l'alimentatore finché non scende \(Wording.percent(limit, after: "al"))."
        case .heatPaused:
            return "La batteria supera i \(status.settings.maxTemperature) °C: la ricarica riprende quando si raffredda."
        case .toppingUp:
            return "Ricarica al 100% richiesta: il limite torna quando stacchi l'alimentatore o tra 24 ore."
        case .onBattery:
            return limit >= 100 ? "Il Mac va a batteria." : "Il Mac va a batteria; collegato, si fermerà \(Wording.percent(limit, after: "al"))."
        }
    }

    static func color(_ state: ChargeState) -> Color {
        switch state {
        case .charging, .toppingUp: .green
        case .holding: .accentColor
        case .discharging: .teal
        case .heatPaused: .orange
        case .onBattery: Color(nsColor: .secondaryLabelColor)
        }
    }

    static func symbol(_ state: ChargeState) -> String {
        switch state {
        case .charging, .toppingUp: "bolt.fill"
        case .holding: "pause.fill"
        case .discharging: "arrow.down"
        case .heatPaused: "thermometer.high"
        case .onBattery: "battery.75percent"
        }
    }

    static func symbol(_ kind: ControllerEvent.Kind) -> String {
        switch kind {
        case .started: "power"
        case .settingsChanged: "slider.horizontal.3"
        case .limitRestored: "arrow.uturn.backward"
        case .dischargeStarted: "powerplug"
        case .dischargeFinished: "powerplug.fill"
        case .heatPaused: "thermometer.high"
        case .heatResumed: "thermometer.medium"
        case .topUpStarted: "battery.100percent.bolt"
        case .topUpFinished: "battery.75percent"
        case .sleepGuard: "moon.zzz"
        case .failure: "exclamationmark.triangle.fill"
        }
    }

    static func color(_ kind: ControllerEvent.Kind) -> Color {
        switch kind {
        case .failure: .red
        case .heatPaused: .orange
        case .limitRestored: .accentColor
        case .dischargeStarted, .dischargeFinished: .teal
        case .topUpStarted, .topUpFinished: .green
        default: .secondary
        }
    }
}
