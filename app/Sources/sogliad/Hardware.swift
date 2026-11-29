import Foundation
import IOKit
import SMCBridge
import SogliaKit

/// Reads the battery from the AppleSmartBattery registry entry. The registry
/// no longer publishes a temperature, so that comes from the SMC.
enum Battery {
    static func read() -> BatteryReading? {
        let service = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("AppleSmartBattery"))
        guard service != IO_OBJECT_NULL else { return nil }
        defer { IOObjectRelease(service) }

        var unmanaged: Unmanaged<CFMutableDictionary>?
        guard IORegistryEntryCreateCFProperties(service, &unmanaged, kCFAllocatorDefault, 0) == KERN_SUCCESS,
              let properties = unmanaged?.takeRetainedValue() as? [String: Any],
              let percent = int(properties["CurrentCapacity"]) else { return nil }
        let data = properties["BatteryData"] as? [String: Any] ?? [:]
        let adapter = properties["AdapterDetails"] as? [String: Any]

        return BatteryReading(
            percent: percent,
            isCharging: properties["IsCharging"] as? Bool ?? false,
            externalConnected: properties["ExternalConnected"] as? Bool ?? false,
            fullyCharged: properties["FullyCharged"] as? Bool ?? false,
            temperature: SMC.batteryTemperature(),
            cycleCount: int(properties["CycleCount"]) ?? 0,
            designCapacity: int(data["DesignCapacity"]) ?? int(properties["DesignCapacity"]) ?? 0,
            nominalCapacity: int(data["NominalChargeCapacity"]) ?? int(properties["NominalChargeCapacity"]) ?? 0,
            fullChargeCapacity: int(data["FullChargeCapacity"]) ?? 0,
            voltage: int(properties["Voltage"]) ?? 0,
            amperage: int(properties["Amperage"]) ?? 0,
            adapterWatts: int(adapter?["Watts"]),
            // 65535 means macOS is still estimating.
            timeRemaining: int(properties["TimeRemaining"]).flatMap { $0 > 0 && $0 < 65535 ? $0 : nil }
        )
    }

    /// Amperage is signed but stored by the kernel as a 64-bit number, so
    /// every value goes through Int64 to keep its sign.
    private static func int(_ value: Any?) -> Int? {
        (value as? NSNumber).map { Int($0.int64Value) }
    }
}

/// The AppleSMC keys Soglia uses. CHIE set to 0x08 disconnects the adapter
/// from the battery, so the Mac runs on battery with the cable plugged in.
enum SMC {
    private static let lock = NSLock()

    static func batteryTemperature() -> Double? {
        guard let (bytes, type) = read("TB0T"), type.hasPrefix("flt"), bytes.count == 4 else { return nil }
        let bits = UInt32(bytes[0]) | UInt32(bytes[1]) << 8 | UInt32(bytes[2]) << 16 | UInt32(bytes[3]) << 24
        let value = Double(Float(bitPattern: bits))
        return value > 0 && value < 100 ? value : nil
    }

    static func isAdapterCut() -> Bool? {
        guard let (bytes, _) = read("CHIE"), let value = bytes.first else { return nil }
        return value == 0x08
    }

    static func setAdapterCut(_ cut: Bool) -> Bool {
        write("CHIE", [cut ? 0x08 : 0x00])
    }

    static func rawAdapterKey() -> String {
        guard let (bytes, _) = read("CHIE") else { return "non leggibile" }
        return bytes.map { String(format: "%02x", $0) }.joined()
    }

    private static func read(_ key: String) -> ([UInt8], String)? {
        lock.lock()
        defer { lock.unlock() }
        guard smc_open() == 0 else { return nil }
        var bytes = [UInt8](repeating: 0, count: 32)
        var size: UInt32 = 0
        var type = [CChar](repeating: 0, count: 5)
        guard smc_read(key, &bytes, &size, &type) == 0 else { return nil }
        let typeName = String(decoding: type.prefix(4).map { UInt8(bitPattern: $0) }, as: UTF8.self)
        return (Array(bytes.prefix(Int(size))), typeName)
    }

    private static func write(_ key: String, _ bytes: [UInt8]) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        guard smc_open() == 0 else { return false }
        return smc_write(key, bytes, UInt32(bytes.count)) == 0
    }
}
