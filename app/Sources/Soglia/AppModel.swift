import Foundation
import Observation
import SogliaKit

/// The app's view of sogliad, shared by the menu bar item and the settings
/// window so both always show the same state.
@MainActor
@Observable
final class AppModel {
    private static let showPercentKey = "showPercentInMenuBar"

    let client = DaemonClient()

    private(set) var status: ControllerStatus?
    private(set) var daemonError: String?
    private(set) var history: HistoryPayload?
    private(set) var healthHistory: [HealthSnapshot] = []
    private(set) var events: [ControllerEvent] = []
    private(set) var diagnostics: [Diagnostics.Entry] = []
    private(set) var busy = false
    private(set) var opensAtLogin = LoginItem.isEnabled
    var actionError: String?
    var historyHours = 24 {
        didSet { Task { await refreshHistory() } }
    }

    var showPercent: Bool {
        didSet {
            UserDefaults.standard.set(showPercent, forKey: Self.showPercentKey)
            onStatusChange?()
        }
    }

    /// Lets the menu bar item redraw as soon as something changes.
    @ObservationIgnored var onStatusChange: (() -> Void)?

    init() {
        showPercent = UserDefaults.standard.object(forKey: Self.showPercentKey) as? Bool ?? true
    }

    var settings: ChargeSettings {
        status?.settings ?? .default
    }

    var versionMismatch: Bool {
        guard let version = status?.version else { return false }
        return version != AppVersion.build && AppVersion.build != "dev"
    }

    // MARK: - Refresh

    func refreshStatus() async {
        do {
            apply(try await client.status())
            daemonError = nil
        } catch {
            daemonError = error.localizedDescription
        }
        onStatusChange?()
    }

    func refreshDetails() async {
        await refreshHistory()
        events = (try? await client.call("events", as: [ControllerEvent].self)) ?? events
        diagnostics = (try? await client.call("diagnostics", as: Diagnostics.self).entries) ?? diagnostics
    }

    func refreshHealth() async {
        guard let payload = try? await client.call("history", params: HistoryRequest(hours: 1), as: HistoryPayload.self) else { return }
        healthHistory = payload.health
    }

    private func refreshHistory() async {
        history = (try? await client.call("history", params: HistoryRequest(hours: historyHours), as: HistoryPayload.self)) ?? history
    }

    // MARK: - Actions

    func setLimit(_ limit: Int) {
        change { $0.limit = limit }
    }

    func change(_ edit: @escaping (inout ChargeSettings) -> Void) {
        var settings = settings
        edit(&settings)
        guard settings != status?.settings else { return }
        perform { try await self.client.update(settings) }
    }

    func setOpensAtLogin(_ enabled: Bool) {
        do {
            try LoginItem.set(enabled)
        } catch {
            actionError = "Avvio al login non modificato: \(error.localizedDescription)"
        }
        opensAtLogin = LoginItem.isEnabled
    }

    func setTopUp(_ active: Bool) {
        perform { try await self.client.setTopUp(active) }
    }

    private func perform(_ operation: @escaping @MainActor () async throws -> ControllerStatus) {
        busy = true
        Task {
            defer { busy = false }
            do {
                apply(try await operation())
                actionError = nil
                events = (try? await client.call("events", as: [ControllerEvent].self)) ?? events
            } catch {
                actionError = error.localizedDescription
            }
            onStatusChange?()
        }
    }

    private func apply(_ new: ControllerStatus) {
        if new != status {
            status = new
        }
    }
}
