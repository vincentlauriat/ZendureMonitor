import Foundation

/// Usable capacity of a battery pack, from the `packType` code of `packData`.
///
/// zenSDK documents `packType` as "Reserved" and the report carries no
/// capacity, so only codes identified on real installations are listed:
/// - 350: SolarFlow 2400 Pro built-in battery, 2.4 kWh
/// - 500: AB3000L expansion battery, 2.88 kWh (60 Ah, 48 V)
/// The pairing was checked on a 2400 Pro + AB3000L: at the same charge level
/// the 500 pack carries 1.2× the current of the 350 pack, the capacity ratio.
public enum BatteryPack {
    public static func capacityWh(packType: Int?) -> Double? {
        switch packType {
        case 350: return 2400
        case 500: return 2880
        default: return nil
        }
    }

    /// Total capacity of the installation, or nil when there is no pack or any
    /// pack is unknown: a partial sum would understate every kWh shown.
    public static func totalCapacityWh(packTypes: [Int?]) -> Double? {
        guard !packTypes.isEmpty else { return nil }
        var total = 0.0
        for type in packTypes {
            guard let wh = capacityWh(packType: type) else { return nil }
            total += wh
        }
        return total
    }

    /// Energy stored at `percent` state of charge.
    public static func storedWh(percent: Double, capacityWh: Double) -> Double {
        min(max(percent, 0), 100) / 100 * capacityWh
    }
}
