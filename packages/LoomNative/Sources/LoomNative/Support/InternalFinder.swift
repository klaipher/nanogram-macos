import Foundation
import IOKit.ps

public class InternalFinder {
    private var serviceInternal: io_connect_t = 0 // io_object_t
    public init() { }

    fileprivate func open() {
        let port: mach_port_t
        if #available(macOS 12.0, *) {
            port = kIOMainPortDefault
        } else {
            port = kIOMasterPortDefault
        }
        self.serviceInternal = IOServiceGetMatchingService(port, IOServiceMatching("AppleSmartBattery"))
    }

    fileprivate func close() {
        let _ = IOServiceClose(self.serviceInternal)
        self.serviceInternal = 0
    }

    public func getInternalBattery() -> InternalBattery? {
        self.open()

        if self.serviceInternal == 0 {
            return nil
        }

        let battery = self.getBatteryData()

        self.close()

        return battery
    }

    fileprivate func getBatteryData() -> InternalBattery {
        let battery = InternalBattery()

        battery.currentCapacity = self.getIntValue("CurrentCapacity" as CFString)
        battery.maxCapacity = self.getIntValue("MaxCapacity" as CFString)

        return battery
    }

    fileprivate func getIntValue(_ identifier: CFString) -> Int? {
        if let value = IORegistryEntryCreateCFProperty(self.serviceInternal, identifier, kCFAllocatorDefault, 0) {
            return value.takeRetainedValue() as? Int
        }

        return nil
    }
}
