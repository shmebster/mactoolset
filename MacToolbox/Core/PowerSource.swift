import Foundation
import IOKit.ps

/// Питание Mac: от сети или от батареи и сколько осталось заряда.
struct PowerState: Equatable {
    var isOnAC: Bool
    /// Есть ли встроенная батарея (у Mac mini, iMac, Mac Studio её нет).
    var hasBattery: Bool
    /// Заряд в процентах, если батарея есть.
    var batteryPercent: Int?

    static func current() -> PowerState {
        guard let info = IOPSCopyPowerSourcesInfo()?.takeRetainedValue() else {
            return PowerState(isOnAC: true, hasBattery: false, batteryPercent: nil)
        }
        let providing = IOPSGetProvidingPowerSourceType(info)?.takeUnretainedValue() as String?
        var state = PowerState(isOnAC: providing != kIOPMBatteryPowerKey, hasBattery: false, batteryPercent: nil)

        let sources = IOPSCopyPowerSourcesList(info)?.takeRetainedValue() as? [CFTypeRef] ?? []
        for source in sources {
            guard let description = IOPSGetPowerSourceDescription(info, source)?.takeUnretainedValue() as? [String: Any],
                  description[kIOPSTypeKey] as? String == kIOPSInternalBatteryType
            else { continue }
            state.hasBattery = true
            if let current = description[kIOPSCurrentCapacityKey] as? Int,
               let max = description[kIOPSMaxCapacityKey] as? Int, max > 0 {
                state.batteryPercent = current * 100 / max
            }
        }
        return state
    }
}

/// Сообщает об изменениях питания: подключили или отключили зарядку, изменился заряд.
@MainActor
final class PowerMonitor {
    private var source: CFRunLoopSource?
    private var onChange: (@MainActor () -> Void)?

    private static var current: PowerMonitor?

    func start(_ onChange: @escaping @MainActor () -> Void) {
        stop()
        self.onChange = onChange
        Self.current = self
        // Колбэк — C-функция без контекста, поэтому монитор находит себя через статическую ссылку.
        // Источник добавлен в главный run loop, значит колбэк приходит на главном потоке.
        guard let source = IOPSNotificationCreateRunLoopSource({ _ in
            MainActor.assumeIsolated { PowerMonitor.current?.onChange?() }
        }, nil)?.takeRetainedValue() else { return }
        CFRunLoopAddSource(CFRunLoopGetMain(), source, .defaultMode)
        self.source = source
    }

    func stop() {
        if let source { CFRunLoopRemoveSource(CFRunLoopGetMain(), source, .defaultMode) }
        source = nil
        onChange = nil
        if Self.current === self { Self.current = nil }
    }
}
