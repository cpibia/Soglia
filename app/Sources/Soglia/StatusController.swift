import AppKit
import SogliaKit

/// The menu bar item: the battery icon, and a native menu with the state,
/// the limit and the quick actions, refreshed from sogliad.
@MainActor
final class StatusController: NSObject, NSMenuDelegate {
    private static let presets = [50, 60, 70, 80, 90]

    private let model = AppModel()
    private let statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
    private let menu = NSMenu()
    private lazy var settingsWindow = SettingsWindowController(model: model)
    private var pollTask: Task<Void, Never>?

    override init() {
        super.init()
        menu.delegate = self
        menu.autoenablesItems = false
        statusItem.menu = menu
        statusItem.button?.imagePosition = .imageLeading
        model.onStatusChange = { [weak self] in self?.updateButton() }
        updateButton()
        startPolling()
    }

    private func startPolling() {
        pollTask = Task { [weak self] in
            var round = 0
            var knownCycles: Int?
            while !Task.isCancelled {
                guard let self else { return }
                await self.model.refreshStatus()
                let cycles = self.model.status?.reading?.cycleCount
                if round % 720 == 0 || cycles != knownCycles {
                    await self.model.refreshHealth()
                    knownCycles = cycles
                }
                round += 1
                try? await Task.sleep(for: .seconds(5))
            }
        }
    }

    private func updateButton() {
        guard let button = statusItem.button else { return }
        let status = model.status
        let percent = model.daemonError == nil ? status?.reading?.percent : nil
        button.image = StatusIcon.image(percent: percent, limit: status?.settings.limit ?? 100, state: status?.state)

        let title = NSMutableAttributedString()
        if model.showPercent, let percent {
            title.append(NSAttributedString(string: " \(percent)%", attributes: [
                .font: NSFont.monospacedDigitSystemFont(ofSize: NSFont.systemFontSize - 0.5, weight: .regular),
            ]))
        }
        if model.daemonError != nil || status?.lastError != nil {
            title.append(NSAttributedString(string: " ●", attributes: [.foregroundColor: NSColor.systemRed, .font: NSFont.systemFont(ofSize: 9)]))
        }
        button.attributedTitle = title
        if let error = model.daemonError {
            button.toolTip = "Soglia: \(error)"
        } else if let status, let reading = status.reading {
            button.toolTip = "Soglia: \(reading.percent)%, \(status.state.title.lowercased()), limite \(Labels.limit(status.settings.limit))"
        }
    }

    // MARK: - Menu

    func menuNeedsUpdate(_ menu: NSMenu) {
        rebuildMenu()
    }

    private func rebuildMenu() {
        menu.removeAllItems()

        guard model.daemonError == nil, let status = model.status else {
            menu.addItem(disabled: "sogliad non raggiungibile", bold: true)
            if let error = model.daemonError {
                menu.addItem(disabled: error)
            }
            menu.addItem(disabled: "Installa o aggiorna con scripts/update.sh")
            menu.addItem(.separator())
            menu.addItem(action("Impostazioni…", #selector(openSettings), key: ","))
            menu.addItem(action("Esci da Soglia", #selector(quit), key: "q"))
            return
        }

        if let reading = status.reading {
            menu.addItem(disabled: "Batteria \(reading.percent)% · \(status.state.title)", bold: true)
            menu.addItem(disabled: Labels.power(status))
            if let health = reading.health {
                menu.addItem(disabled: "Capacità massima \(Wording.percent(health)) · \(reading.cycleCount) cicli")
            }
            let history = model.healthHistory
            if let day = history.lastCycleDay, let line = Wording.lastCycle(day: day) {
                menu.addItem(disabled: line)
            } else if let first = history.first, let line = Wording.noCycleSince(day: first.day) {
                menu.addItem(disabled: line)
            }
        }
        if let error = status.lastError {
            menu.addItem(warning: error)
        }
        if let error = model.actionError {
            menu.addItem(warning: error)
        }
        menu.addItem(.separator())

        let limitItem = NSMenuItem(title: "Limite di carica: \(Labels.limit(status.settings.limit))", action: nil, keyEquivalent: "")
        limitItem.submenu = makeLimitMenu(selected: status.settings.limit)
        menu.addItem(limitItem)

        let topUp = action(status.topUpActive ? "Ricarica al 100% in corso" : "Carica al 100% ora", #selector(toggleTopUp))
        topUp.state = status.topUpActive ? .on : .off
        topUp.isEnabled = status.settings.limit < 100
        topUp.toolTip = "Una volta sola: il limite torna quando stacchi l'alimentatore sopra il 95% o dopo 24 ore."
        menu.addItem(topUp)

        let discharge = action("Scarica fino al limite", #selector(toggleDischarge))
        discharge.state = status.settings.dischargeToLimit ? .on : .off
        discharge.toolTip = "Sopra il limite, con l'alimentatore collegato, Soglia lo stacca finché la batteria non scende."
        menu.addItem(discharge)
        menu.addItem(.separator())

        menu.addItem(action("Impostazioni…", #selector(openSettings), key: ","))
        menu.addItem(.separator())
        if model.versionMismatch {
            menu.addItem(disabled: "Demone \(status.version), app \(AppVersion.build)")
            menu.addItem(disabled: "Aggiorna con scripts/update.sh")
        }
        let loginItem = action("Apri al login", #selector(toggleLoginItem))
        loginItem.state = LoginItem.isEnabled ? .on : .off
        menu.addItem(loginItem)
        menu.addItem(disabled: "Soglia \(AppVersion.short)")
        menu.addItem(action("Esci da Soglia", #selector(quit), key: "q"))
    }

    private func makeLimitMenu(selected: Int) -> NSMenu {
        let submenu = NSMenu()
        submenu.autoenablesItems = false
        if selected < 100, !Self.presets.contains(selected) {
            let custom = action("\(selected)%", #selector(selectLimit(_:)), object: selected)
            custom.state = .on
            submenu.addItem(custom)
            submenu.addItem(.separator())
        }
        for preset in Self.presets {
            let item = action("\(preset)%", #selector(selectLimit(_:)), object: preset)
            item.state = preset == selected ? .on : .off
            submenu.addItem(item)
        }
        submenu.addItem(.separator())
        let none = action("Nessun limite", #selector(selectLimit(_:)), object: 100)
        none.state = selected >= 100 ? .on : .off
        submenu.addItem(none)
        return submenu
    }

    // MARK: - Actions

    @objc private func selectLimit(_ sender: NSMenuItem) {
        guard let limit = sender.representedObject as? Int else { return }
        model.setLimit(limit)
    }

    @objc private func toggleTopUp() {
        model.setTopUp(!(model.status?.topUpActive ?? false))
    }

    @objc private func toggleDischarge() {
        model.change { $0.dischargeToLimit.toggle() }
    }

    @objc private func openSettings() {
        settingsWindow.show()
    }

    @objc private func toggleLoginItem() {
        model.setOpensAtLogin(!LoginItem.isEnabled)
    }

    @objc private func quit() {
        NSApp.terminate(nil)
    }

    private func action(_ title: String, _ selector: Selector, key: String = "", object: Any? = nil) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: selector, keyEquivalent: key)
        item.target = self
        item.representedObject = object
        return item
    }
}

private extension NSMenu {
    @discardableResult
    func addItem(disabled title: String, bold: Bool = false) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: nil, keyEquivalent: "")
        item.isEnabled = false
        if bold {
            item.attributedTitle = NSAttributedString(string: title, attributes: [
                .font: NSFont.boldSystemFont(ofSize: NSFont.systemFontSize),
                .foregroundColor: NSColor.secondaryLabelColor,
            ])
        }
        addItem(item)
        return item
    }

    func addItem(warning title: String) {
        let item = addItem(disabled: title)
        item.image = NSImage(systemSymbolName: "exclamationmark.triangle.fill", accessibilityDescription: "Attenzione")?
            .withSymbolConfiguration(.init(paletteColors: [.systemOrange]))
    }
}
