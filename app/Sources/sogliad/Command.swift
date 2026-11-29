import Foundation
import SogliaKit

/// One binary for the daemon and the command line: launchd starts it with
/// "run", /usr/local/bin/soglia points at it for everything else.
enum Command {
    static func run(_ arguments: [String]) -> Never {
        let command = arguments.first ?? "status"
        let rest = Array(arguments.dropFirst())
        switch command {
        case "run": runDaemon()
        case "status": printStatus()
        case "limit": setLimit(rest.first)
        case "topup": setTopUp(rest.first)
        case "events": printEvents()
        case "diagnostics": printDiagnostics()
        case "reset": reset()
        case "version", "--version": print(Store().version)
        case "help", "-h", "--help": printUsage()
        default:
            printUsage()
            exit(64)
        }
        exit(0)
    }

    private static func printUsage() {
        print("""
        Uso: soglia [comando]

          status            stato della batteria e del limite (predefinito)
          limit <20-100>    imposta il limite di carica; 100 lo toglie
          topup [on|off]    carica al 100% una volta, poi torna al limite
          events            ultimi eventi del demone
          diagnostics       valori grezzi di macOS e del controller SMC
          reset             toglie il limite e ricollega l'alimentatore (root)
          version           versione installata
        """)
    }

    // MARK: - Daemon

    private static func runDaemon() -> Never {
        guard getuid() == 0 else { fail("sogliad run va avviato come root da launchd") }
        signal(SIGPIPE, SIG_IGN)

        let store = Store()
        do {
            try store.prepare()
        } catch {
            fail("cartella dei dati non disponibile: \(error.localizedDescription)")
        }
        let controller = Controller(store: store)
        let server = ControlServer(router: RequestRouter(controller: controller))
        do {
            try server.start()
        } catch {
            fail("socket di controllo non disponibile: \(error.localizedDescription)")
        }
        let power = PowerEvents(controller: controller)
        power.start()
        controller.start()

        let signals = [SIGTERM, SIGINT].map { number in
            signal(number, SIG_IGN)
            let source = DispatchSource.makeSignalSource(signal: number, queue: .main)
            source.setEventHandler {
                writeLog("Arresto richiesto")
                controller.shutdown()
                server.stop()
                exit(0)
            }
            source.resume()
            return source
        }
        withExtendedLifetime((signals, power)) {
            CFRunLoopRun()
        }
        exit(0)
    }

    private static func reset() {
        guard getuid() == 0 else { fail("reset richiede i permessi di root: sudo soglia reset") }
        let restored = SMC.setAdapterCut(false)
        let cleared = NativeLimit.write(limit: 100)
        print(restored ? "Alimentatore ricollegato" : "Alimentatore: scrittura SMC non riuscita")
        print(cleared ? "Limite di macOS tolto" : "Limite di macOS: preferenze non salvate")
        if !(restored && cleared) { exit(1) }
    }

    // MARK: - Client

    private static func printStatus() {
        let status: ControllerStatus
        do {
            status = try SocketClient.call("status", as: ControllerStatus.self)
        } catch {
            fail(error.localizedDescription)
        }
        print("Soglia \(status.version)")
        if let reading = status.reading {
            var battery = "\(reading.percent)%, \(status.state.title.lowercased())"
            if let temperature = reading.temperature {
                battery += ", \(Wording.temperature(temperature))"
            }
            row("Batteria", battery)
            row("Alimentatore", adapterDescription(reading, cut: status.adapterCut))
            if let health = reading.health {
                row("Salute", "\(Wording.percent(health)), \(reading.cycleCount) cicli")
            }
        }
        row("Limite", limitDescription(status))
        if status.topUpActive {
            row("Ricarica", "al 100% fino allo stacco dell'alimentatore")
        }
        if status.restoredCount > 0 {
            row("Ripristini", "\(status.restoredCount) dall'avvio del demone")
        }
        if let error = status.lastError {
            row("Errore", error)
        }
    }

    private static func setLimit(_ argument: String?) {
        guard let argument, let limit = Int(argument), ChargeSettings.limitRange.contains(limit) else {
            fail("indica un limite tra \(ChargeSettings.limitRange.lowerBound) e \(ChargeSettings.limitRange.upperBound)")
        }
        do {
            var settings = try SocketClient.call("status", as: ControllerStatus.self).settings
            settings.limit = limit
            let status = try SocketClient.call("update", params: settings, as: ControllerStatus.self)
            row("Limite", limitDescription(status))
        } catch {
            fail(error.localizedDescription)
        }
    }

    private static func setTopUp(_ argument: String?) {
        let active: Bool
        switch argument ?? "on" {
        case "on": active = true
        case "off": active = false
        default: fail("usa topup on oppure topup off")
        }
        do {
            let status = try SocketClient.call("topUp", params: TopUpRequest(active: active), as: ControllerStatus.self)
            print(status.topUpActive ? "Ricarica al 100% attiva" : "Limite \(Wording.percent(status.settings.limit, after: "al"))")
        } catch {
            fail(error.localizedDescription)
        }
    }

    private static func printEvents() {
        do {
            let events = try SocketClient.call("events", as: [ControllerEvent].self)
            for event in events.prefix(30).reversed() {
                print("\(event.time.formatted(.dateTime.day().month(.twoDigits).year().hour().minute().locale(Wording.italian)))  \(event.message)")
            }
        } catch {
            fail(error.localizedDescription)
        }
    }

    private static func printDiagnostics() {
        do {
            let diagnostics = try SocketClient.call("diagnostics", as: Diagnostics.self)
            let width = diagnostics.entries.map(\.name.count).max() ?? 0
            for entry in diagnostics.entries {
                print(entry.name.padding(toLength: width + 2, withPad: " ", startingAt: 0) + entry.value)
            }
        } catch {
            fail(error.localizedDescription)
        }
    }

    // MARK: - Formatting

    private static func limitDescription(_ status: ControllerStatus) -> String {
        let chosen = status.settings.limit >= 100 ? "nessuno" : "\(status.settings.limit)%"
        let macOS = status.native.storedLimit >= 100 ? "spento" : "\(status.native.storedLimit)%"
        var text = "\(chosen) (macOS \(macOS)"
        if let agentLimit = status.native.agentLimit, status.native.agentEnabled == true, agentLimit != status.native.storedLimit {
            text += ", PowerUIAgent \(agentLimit)%"
        }
        if status.targetLimit != status.settings.limit {
            text += ", ora \(status.targetLimit)%"
        }
        return text + ")"
    }

    private static func adapterDescription(_ reading: BatteryReading, cut: Bool) -> String {
        if cut { return "staccato da Soglia per scaricare" }
        guard reading.externalConnected else { return "non collegato" }
        return reading.adapterWatts.map { "collegato, \($0) W" } ?? "collegato"
    }

    private static func row(_ label: String, _ value: String) {
        print(label.padding(toLength: 14, withPad: " ", startingAt: 0) + value)
    }

    private static func fail(_ message: String) -> Never {
        FileHandle.standardError.write(Data("soglia: \(message)\n".utf8))
        exit(1)
    }
}
