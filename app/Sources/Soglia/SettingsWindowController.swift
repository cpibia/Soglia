import AppKit
import SwiftUI

/// Owns the settings window, refreshed while it is open.
@MainActor
final class SettingsWindowController: NSObject, NSWindowDelegate {
    private let model: AppModel
    private let ui = SettingsUIState()
    private var window: NSWindow?
    private var pollTask: Task<Void, Never>?

    init(model: AppModel) {
        self.model = model
        super.init()
    }

    func show() {
        let window = window ?? makeWindow()
        self.window = window
        startPolling()
        window.showFromMenuBar()
    }

    func windowWillClose(_ notification: Notification) {
        pollTask?.cancel()
        pollTask = nil
    }

    private func startPolling() {
        guard pollTask == nil else { return }
        pollTask = Task { [weak self] in
            var round = 0
            while !Task.isCancelled {
                guard let self else { return }
                await self.model.refreshStatus()
                if round % 5 == 0 {
                    await self.model.refreshDetails()
                }
                round += 1
                try? await Task.sleep(for: .seconds(4))
            }
        }
    }

    private func makeWindow() -> NSWindow {
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 900, height: 680),
            styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )
        window.title = "Impostazioni di Soglia"
        window.titleVisibility = .hidden
        window.titlebarAppearsTransparent = true
        window.isReleasedWhenClosed = false
        window.contentView = NSHostingView(rootView: SettingsView(model: model, ui: ui))
        window.delegate = self
        window.setFrameAutosaveName("Settings")
        if !window.setFrameUsingName("Settings") {
            window.center()
        }
        return window
    }
}
