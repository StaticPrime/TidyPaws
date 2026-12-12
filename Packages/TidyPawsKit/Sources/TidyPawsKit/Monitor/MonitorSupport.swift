import Foundation
import IOKit

/// The sums the menu bar's readers share. Counters only ever grow, so how fast something is happening comes from two
/// readings of a counter and the time between them.
public enum MonitorMath {
    /// How much a counter grew each second between two readings; nil when there's no time between them, or the
    /// counter went backwards, as when a drive was ejected or the Mac restarted.
    public static func rate(from previous: UInt64, to current: UInt64, over seconds: TimeInterval) -> Double? {
        guard seconds > 0, current >= previous else { return nil }
        return Double(current - previous) / seconds
    }

    /// `part` as a share of `whole`, from 0 to 1; nil when there's no whole to share.
    public static func fraction(_ part: Double, of whole: Double) -> Double? {
        guard whole > 0, part.isFinite, whole.isFinite else { return nil }
        return min(max(part / whole, 0), 1)
    }
}

/// Reads kernel values by name. Each value is read into memory of exactly its type's size, and a value of any other
/// size is refused rather than misread.
enum MonitorSysctl {
    static func value<T>(_ name: String, as type: T.Type) -> T? {
        var size = MemoryLayout<T>.size
        let buffer = UnsafeMutableRawPointer.allocate(byteCount: max(size, 1), alignment: MemoryLayout<T>.alignment)
        defer { buffer.deallocate() }
        guard sysctlbyname(name, buffer, &size, nil, 0) == 0, size == MemoryLayout<T>.size else { return nil }
        return buffer.load(as: T.self)
    }

    /// A whole number, whichever width the kernel keeps it in.
    static func integer(_ name: String) -> Int? {
        if let value = value(name, as: Int32.self) { return Int(value) }
        return value(name, as: Int64.self).map { Int($0) }
    }
}

/// Reads the I/O Registry, where macOS describes its hardware. Every object it hands out is released.
enum MonitorRegistry {
    /// One property of each service `matching` finds.
    static func property(_ key: String, matching: CFDictionary) -> [Any] {
        services(matching) { service in
            IORegistryEntryCreateCFProperty(service, key as CFString, kCFAllocatorDefault, 0)?.takeRetainedValue()
        }
    }

    /// Every property of each service `matching` finds.
    static func properties(matching: CFDictionary) -> [[String: Any]] {
        services(matching) { service in
            var properties: Unmanaged<CFMutableDictionary>?
            guard IORegistryEntryCreateCFProperties(service, &properties, kCFAllocatorDefault, 0) == KERN_SUCCESS else {
                return nil
            }
            return properties?.takeRetainedValue() as? [String: Any]
        }
    }

    private static func services<T>(_ matching: CFDictionary, _ read: (io_service_t) -> T?) -> [T] {
        var iterator: io_iterator_t = 0
        guard IOServiceGetMatchingServices(kIOMainPortDefault, matching, &iterator) == KERN_SUCCESS else { return [] }
        defer { IOObjectRelease(iterator) }
        var found: [T] = []
        while case let service = IOIteratorNext(iterator), service != 0 {
            defer { IOObjectRelease(service) }
            if let value = read(service) { found.append(value) }
        }
        return found
    }
}

/// A number from a property list or the I/O Registry, whichever type it came as.
func monitorNumber(_ value: Any?) -> Int64? {
    switch value {
    case let number as NSNumber: number.int64Value
    case let number as Int: Int64(number)
    default: nil
    }
}
