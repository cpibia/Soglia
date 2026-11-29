import Foundation
import IOKit
import IOKit.ps
import IOKit.pwr_mgt

/// Sleep, wake and power source notifications, delivered on the main run
/// loop and forwarded to the controller.
final class PowerEvents: @unchecked Sendable {
    // iokit_common_msg() values; the C macros are not imported into Swift.
    private static let canSystemSleep: natural_t = 0xE000_0270
    private static let systemWillSleep: natural_t = 0xE000_0280
    private static let systemHasPoweredOn: natural_t = 0xE000_0300

    private let controller: Controller
    private var rootPort: io_connect_t = 0
    private var notifier: io_object_t = 0
    private var notificationPort: IONotificationPortRef?

    init(controller: Controller) {
        self.controller = controller
    }

    func start() {
        let context = Unmanaged.passUnretained(self).toOpaque()

        rootPort = IORegisterForSystemPower(context, &notificationPort, { context, _, messageType, argument in
            guard let context else { return }
            Unmanaged<PowerEvents>.fromOpaque(context).takeUnretainedValue().handle(messageType, argument)
        }, &notifier)
        if rootPort != 0, let notificationPort {
            CFRunLoopAddSource(CFRunLoopGetMain(), IONotificationPortGetRunLoopSource(notificationPort).takeUnretainedValue(), .defaultMode)
        } else {
            writeLog("Notifiche di sospensione non disponibili")
        }

        let powerSource = IOPSNotificationCreateRunLoopSource({ context in
            guard let context else { return }
            Unmanaged<PowerEvents>.fromOpaque(context).takeUnretainedValue().controller.refresh()
        }, context)
        if let source = powerSource?.takeRetainedValue() {
            CFRunLoopAddSource(CFRunLoopGetMain(), source, .defaultMode)
        }
    }

    private func handle(_ messageType: natural_t, _ argument: UnsafeMutableRawPointer?) {
        switch messageType {
        case Self.systemWillSleep:
            controller.prepareForSleep()
            IOAllowPowerChange(rootPort, Int(bitPattern: argument))
        case Self.canSystemSleep:
            IOAllowPowerChange(rootPort, Int(bitPattern: argument))
        case Self.systemHasPoweredOn:
            controller.refresh()
        default:
            break
        }
    }
}
