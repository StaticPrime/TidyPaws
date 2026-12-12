import Foundation
import IOKit
import IOKit.ps

/// The battery panel's figures, for a Mac with a battery of its own.
public struct BatterySnapshot: Codable, Sendable, Equatable {
    /// What System Settings says of the battery: whether it's working as it should.
    public enum Condition: String, Codable, Sendable, CaseIterable {
        case normal, serviceRecommended, unknown

        public var title: String {
            switch self {
            case .normal: "Normal"
            case .serviceRecommended: "Service Recommended"
            case .unknown: "Unknown"
            }
        }
    }

    /// How full it is, from 0 to 100.
    public var charge: Int
    public var isCharging: Bool
    /// Whether a power adapter is connected, charging or not.
    public var onPower: Bool
    /// Minutes until empty on battery, or until full while charging; nil while macOS is still working it out.
    public var minutesRemaining: Int?
    public var cycleCount: Int?
    /// What it held when new, and what it holds when full now, in mAh.
    public var designCapacity: Int?
    public var fullCapacity: Int?
    /// System Settings' Maximum Capacity, as a percentage, on the Macs whose battery reports it.
    public var maximumCapacityPercent: Int?
    public var condition: Condition
    public var readAt: Date

    public init(charge: Int, isCharging: Bool, onPower: Bool, minutesRemaining: Int? = nil, cycleCount: Int? = nil,
                designCapacity: Int? = nil, fullCapacity: Int? = nil, maximumCapacityPercent: Int? = nil,
                condition: Condition = .unknown, readAt: Date) {
        self.charge = charge
        self.isCharging = isCharging
        self.onPower = onPower
        self.minutesRemaining = minutesRemaining
        self.cycleCount = cycleCount
        self.designCapacity = designCapacity
        self.fullCapacity = fullCapacity
        self.maximumCapacityPercent = maximumCapacityPercent
        self.condition = condition
        self.readAt = readAt
    }

    /// What it holds now as a share of what it held new, from 0 to 1. macOS works out the Maximum Capacity System
    /// Settings shows in its own way, so when the battery doesn't report that, this comes from the capacities and
    /// can differ from it by a point or two.
    public var health: Double? {
        if let maximumCapacityPercent { return MonitorMath.fraction(Double(maximumCapacityPercent), of: 100) }
        guard let designCapacity, let fullCapacity else { return nil }
        return MonitorMath.fraction(Double(fullCapacity), of: Double(designCapacity))
    }
}

/// Reads the battery from IOKit's power sources (`IOPSCopyPowerSourcesInfo`) for its charge and time left, and from
/// the `AppleSmartBattery` registry entry for its cycle count and capacities.
public struct BatteryReader: Sendable {
    public init() {}

    /// nil on a Mac without a battery.
    public func read(now: Date = Date()) -> BatterySnapshot? {
        guard let source = Self.internalBattery() else { return nil }
        let registry = MonitorRegistry.properties(matching: IOServiceMatching("AppleSmartBattery")).first
        return Self.snapshot(powerSource: source, registry: registry, at: now)
    }

    /// The figures from a power source's description and the battery's registry entry. Apple silicon keeps the
    /// capacities in the entry's BatteryData; Intel Macs keep them at its top.
    public static func snapshot(powerSource source: [String: Any], registry: [String: Any]?,
                                at date: Date) -> BatterySnapshot? {
        guard let now = monitorNumber(source[kIOPSCurrentCapacityKey]),
              let most = monitorNumber(source[kIOPSMaxCapacityKey]), most > 0 else { return nil }
        let charging = source[kIOPSIsChargingKey] as? Bool ?? false
        let onPower = source[kIOPSPowerSourceStateKey] as? String == kIOPSACPowerValue
        // Minutes, or -1 while macOS is working it out.
        let minutes = monitorNumber(source[charging ? kIOPSTimeToFullChargeKey : kIOPSTimeToEmptyKey])
            .flatMap { $0 >= 0 && !(onPower && !charging) ? Int($0) : nil }
        let data = registry?["BatteryData"] as? [String: Any]
        func value(_ key: String) -> Int64? { monitorNumber(data?[key]) ?? monitorNumber(registry?[key]) }
        func capacity(_ key: String) -> Int? { value(key).flatMap { $0 > 0 ? Int($0) : nil } }
        // The nominal capacity is the battery's own estimate of a full charge; the raw one moves with each charge.
        var snapshot = BatterySnapshot(charge: Int(min(max(now * 100 / most, 0), 100)), isCharging: charging,
                                       onPower: onPower, minutesRemaining: minutes,
                                       cycleCount: value("CycleCount").map { Int($0) },
                                       designCapacity: capacity("DesignCapacity"),
                                       fullCapacity: capacity("NominalChargeCapacity") ?? capacity("AppleRawMaxCapacity"),
                                       maximumCapacityPercent: value("MaximumCapacityPercent").flatMap {
                                           (1...100).contains($0) ? Int($0) : nil
                                       }, readAt: date)
        snapshot.condition = condition(health: source[kIOPSBatteryHealthKey] as? String,
                                       healthCondition: source[kIOPSBatteryHealthConditionKey] as? String,
                                       permanentFailure: value("PermanentFailureStatus"), capacity: snapshot.health)
        return snapshot
    }

    /// Apple designs batteries to keep 80% of what they held new, and recommends service below that.
    public static let serviceBelow = 0.8

    /// What System Settings would say. Intel Macs' power sources say "Good", "Fair" or "Poor", and name any fault
    /// separately; Apple silicon's say neither, so the battery's own failure flag and its capacity decide.
    public static func condition(health: String?, healthCondition: String?, permanentFailure: Int64? = nil,
                                 capacity: Double? = nil) -> BatterySnapshot.Condition {
        if let healthCondition, !healthCondition.isEmpty { return .serviceRecommended }
        switch health {
        case kIOPSGoodValue: return .normal
        case kIOPSFairValue, kIOPSPoorValue, "Check Battery": return .serviceRecommended
        default: break
        }
        if let permanentFailure, permanentFailure != 0 { return .serviceRecommended }
        guard let capacity else { return .unknown }
        return capacity < serviceBelow ? .serviceRecommended : .normal
    }

    /// The description of the Mac's own battery, from IOKit's power sources.
    static func internalBattery() -> [String: Any]? {
        guard let info = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(),
              let sources = IOPSCopyPowerSourcesList(info)?.takeRetainedValue() as? [CFTypeRef] else { return nil }
        for source in sources {
            guard let description = IOPSGetPowerSourceDescription(info, source)?.takeUnretainedValue()
                as? [String: Any], description[kIOPSTypeKey] as? String == kIOPSInternalBatteryType,
                description[kIOPSIsPresentKey] as? Bool ?? true else { continue }
            return description
        }
        return nil
    }
}

/// A Bluetooth device's battery, as a keyboard, mouse or trackpad reports it.
public struct DeviceBattery: Codable, Sendable, Equatable, Identifiable {
    public var name: String
    /// From 0 to 100.
    public var percent: Int
    /// Its Bluetooth address, when it gives one, which tells two of the same apart.
    public var address: String?

    public var id: String { address ?? name }

    public init(name: String, percent: Int, address: String? = nil) {
        self.name = name
        self.percent = percent
        self.address = address
    }
}

public struct DeviceBatterySnapshot: Codable, Sendable, Equatable {
    public var devices: [DeviceBattery]
    public var readAt: Date

    public init(devices: [DeviceBattery], readAt: Date) {
        self.devices = devices
        self.readAt = readAt
    }
}

/// Reads connected devices' batteries from the I/O Registry, where those that say have a `BatteryPercent`. Not
/// every device says, so this is a best effort: AirPods, for one, keep theirs elsewhere.
public struct DeviceBatteryReader: Sendable {
    public init() {}

    public func read(now: Date = Date()) -> DeviceBatterySnapshot {
        let found = MonitorRegistry.properties(matching: [kIOPropertyExistsMatchKey: "BatteryPercent"] as NSDictionary
            as CFDictionary).compactMap(Self.device)
        var seen: Set<String> = []
        return DeviceBatterySnapshot(devices: found.filter { seen.insert($0.id).inserted }
            .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }, readAt: now)
    }

    /// A device from its registry entry; nil without a battery level in range or a name to show.
    public static func device(from properties: [String: Any]) -> DeviceBattery? {
        guard let percent = monitorNumber(properties["BatteryPercent"]), (0...100).contains(percent),
              let name = (properties["Product"] as? String) ?? (properties["DeviceName"] as? String),
              !name.isEmpty else { return nil }
        let address = (properties["DeviceAddress"] as? String).flatMap { $0.isEmpty ? nil : $0 }
        return DeviceBattery(name: name, percent: Int(percent), address: address)
    }
}
