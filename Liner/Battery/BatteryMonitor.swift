import Foundation
import IOKit.ps
import Observation
import os

/// The Mac's internal battery, for the status row under the clock.
struct BatteryStatus: Equatable {
    var percent: Int
    var isCharging: Bool
    /// Connected to power (may be full or held at a limit by battery optimization, so not charging).
    var onAC: Bool

    var isLow: Bool { percent <= 20 && !onAC }

    /// SF Symbol: ⚡ while charging, a plug when connected but not charging, else a level icon.
    var symbolName: String {
        if isCharging { return "bolt.fill" }
        if onAC { return "powerplug.fill" }
        switch percent {
        case 88...: return "battery.100percent"
        case 63..<88: return "battery.75percent"
        case 38..<63: return "battery.50percent"
        case 13..<38: return "battery.25percent"
        default: return "battery.0percent"
        }
    }

    var accessibilityText: String {
        isCharging ? "Battery \(percent) percent, charging"
            : onAC ? "Battery \(percent) percent, connected to power"
            : "Battery \(percent) percent"
    }

    /// Reads the internal battery via IOKit power sources. nil on Macs without one.
    static func read() -> BatteryStatus? {
        guard let info = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(),
              let sources = IOPSCopyPowerSourcesList(info)?.takeRetainedValue() as? [CFTypeRef]
        else { return nil }
        for source in sources {
            guard let d = IOPSGetPowerSourceDescription(info, source)?.takeUnretainedValue() as? [String: Any],
                  (d[kIOPSTypeKey] as? String) == kIOPSInternalBatteryType,
                  let current = d[kIOPSCurrentCapacityKey] as? Int,
                  let max = d[kIOPSMaxCapacityKey] as? Int, max > 0
            else { continue }
            return BatteryStatus(
                percent: Int((Double(current) / Double(max) * 100).rounded()),
                isCharging: d[kIOPSIsChargingKey] as? Bool ?? false,
                onAC: (d[kIOPSPowerSourceStateKey] as? String) == kIOPSACPowerValue
            )
        }
        return nil
    }
}

/// Keeps `status` current: macOS's power-source change notification (plug/unplug and level
/// changes) plus a once-a-minute backup refresh. One shared instance for the whole app.
@MainActor
@Observable
final class BatteryMonitor {
    static let shared = BatteryMonitor()

    private(set) var status: BatteryStatus?

    @ObservationIgnored private var runLoopSource: CFRunLoopSource?
    @ObservationIgnored private var backup: Task<Void, Never>?
    private static let log = Logger(subsystem: "app.liner.Liner", category: "battery")

    private init() {
        refresh()
        // The callback runs on the main run loop. The singleton lives for the app's lifetime,
        // so an unretained pointer is safe.
        let context = Unmanaged.passUnretained(self).toOpaque()
        if let source = IOPSNotificationCreateRunLoopSource({ ctx in
            guard let ctx else { return }
            let monitor = Unmanaged<BatteryMonitor>.fromOpaque(ctx).takeUnretainedValue()
            MainActor.assumeIsolated { monitor.refresh() }
        }, context)?.takeRetainedValue() {
            CFRunLoopAddSource(CFRunLoopGetMain(), source, .defaultMode)
            runLoopSource = source
        }
        backup = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(60))
                self?.refresh()
            }
        }
    }

    func refresh() {
        let new = BatteryStatus.read()
        guard new != status else { return }
        status = new
        if let new {
            Self.log.notice("battery \(new.percent, privacy: .public)% charging=\(new.isCharging, privacy: .public) ac=\(new.onAC, privacy: .public)")
        } else {
            Self.log.notice("no internal battery")
        }
    }
}
