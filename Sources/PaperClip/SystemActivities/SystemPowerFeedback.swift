import Foundation

enum SystemPowerFeedback {
    static func event(previous: SystemPowerState?, current: SystemPowerState?,
                      lowPowerModeChanged: Bool, lowPowerMode: Bool, threshold: Int) -> SystemHUD? {
        if let previous, let current, previous.onACPower != current.onACPower {
            if !current.onACPower {
                return batteryEvent(.powerDisconnected, title: "Unplugged", symbol: "powerplug", level: current.level)
            }
            return current.charging
                ? batteryEvent(.charging, title: "Charging", symbol: "bolt.fill", level: current.level)
                : batteryEvent(.powerConnected, title: "Plugged in", symbol: "powerplug.fill", level: current.level)
        }

        if let previous, let current, current.onACPower, !previous.charging, current.charging {
            return batteryEvent(.charging, title: "Charging", symbol: "bolt.fill", level: current.level)
        }

        if let previous, let current, current.onACPower, previous.charging, !current.charging {
            return batteryEvent(.powerConnected, title: current.level == 100 ? "Fully charged" : "Not charging",
                                symbol: "powerplug.fill", level: current.level)
        }

        if lowPowerModeChanged {
            return SystemHUD(kind: .lowPowerMode, title: lowPowerMode ? "Low Power" : "Low Power Off", detail: lowPowerMode ? "On" : "Off",
                             fraction: current.map { Double($0.level) / 100 }, symbol: lowPowerMode ? "leaf.fill" : "leaf")
        }

        if let previous, let current, previous.level > threshold, current.level <= threshold, !current.onACPower {
            return batteryEvent(.battery, title: "Low battery", symbol: "battery.25percent", level: current.level)
        }
        return nil
    }

    private static func batteryEvent(_ kind: SystemHUD.Kind, title: String, symbol: String, level: Int) -> SystemHUD {
        SystemHUD(kind: kind, title: title, detail: "\(level)%", fraction: Double(level) / 100, symbol: symbol)
    }
}
