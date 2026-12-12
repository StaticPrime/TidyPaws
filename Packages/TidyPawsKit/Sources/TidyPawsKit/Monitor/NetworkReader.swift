import Foundation
import SystemConfiguration

/// The network panel's figures: what's been received and sent, and how fast, through the interface the Mac is using.
public struct NetworkSnapshot: Codable, Sendable, Equatable {
    /// One network interface's counters since the Mac started.
    public struct Interface: Codable, Sendable, Equatable {
        public var name: String
        public var received: UInt64
        public var sent: UInt64
        public var isUp: Bool

        public init(name: String, received: UInt64, sent: UInt64, isUp: Bool = true) {
            self.name = name
            self.received = received
            self.sent = sent
            self.isUp = isUp
        }
    }

    public var interfaces: [Interface]
    /// The interface the Mac reaches the internet through, as `en0`.
    public var primary: String?
    /// The interfaces counted: the primary one, or every one that's up when there's none.
    public var counted: [String]
    public var received: UInt64
    public var sent: UInt64
    /// Bytes a second since the last read; nil on the first read, or when the Mac changed network in between.
    public var receiveRate: Double?
    public var sendRate: Double?
    public var readAt: Date

    public init(interfaces: [Interface], primary: String?, readAt: Date) {
        self.interfaces = interfaces
        self.primary = primary
        // A VPN's traffic also crosses the interface beneath it, so adding interfaces up would count it twice.
        let chosen = interfaces.filter { $0.name == primary }
        let counting = chosen.isEmpty ? interfaces.filter(\.isUp) : chosen
        counted = counting.map(\.name).sorted()
        received = counting.reduce(0) { $0 &+ $1.received }
        sent = counting.reduce(0) { $0 &+ $1.sent }
        self.readAt = readAt
    }

    /// This reading, with rates worked out from `previous` when both counted the same interfaces.
    public func rates(since previous: NetworkSnapshot) -> NetworkSnapshot {
        var snapshot = self
        guard previous.counted == counted else { return snapshot }
        let seconds = readAt.timeIntervalSince(previous.readAt)
        snapshot.receiveRate = MonitorMath.rate(from: previous.received, to: received, over: seconds)
        snapshot.sendRate = MonitorMath.rate(from: previous.sent, to: sent, over: seconds)
        return snapshot
    }
}

/// Reads each interface's 64-bit counters with `sysctl` `NET_RT_IFLIST2`, whose counters don't start again at 4 GB
/// as `getifaddrs`'s do, and the primary interface from System Configuration. Rates are what happened between two
/// reads, so keep one reader and read it again for each update.
public struct NetworkReader: Sendable {
    private var last: NetworkSnapshot?

    public init() {}

    public mutating func read(now: Date = Date()) -> NetworkSnapshot {
        var snapshot = NetworkSnapshot(interfaces: Self.interfaces(), primary: Self.primaryInterface(), readAt: now)
        if let last { snapshot = snapshot.rates(since: last) }
        last = snapshot
        return snapshot
    }

    /// The interface the Mac reaches the internet through.
    public static func primaryInterface() -> String? {
        for key in ["State:/Network/Global/IPv4", "State:/Network/Global/IPv6"] {
            if let state = SCDynamicStoreCopyValue(nil, key as CFString) as? [String: Any],
               let name = state["PrimaryInterface"] as? String {
                return name
            }
        }
        return nil
    }

    /// Every interface but the loopback one, which only carries the Mac's talk with itself.
    static func interfaces() -> [NetworkSnapshot.Interface] {
        var mib: [Int32] = [CTL_NET, PF_ROUTE, 0, 0, NET_RT_IFLIST2, 0]
        let names = UInt32(mib.count)
        // The list can grow between asking its size and reading it, so there's room to spare and another try.
        for _ in 0..<3 {
            var length = 0
            guard sysctl(&mib, names, nil, &length, nil, 0) == 0, length > 0 else { return [] }
            length += 2048
            var buffer = [UInt8](repeating: 0, count: length)
            let result = buffer.withUnsafeMutableBytes { sysctl(&mib, names, $0.baseAddress, &length, nil, 0) }
            if result == 0 {
                return buffer.withUnsafeBytes { parse(UnsafeRawBufferPointer(rebasing: $0.prefix(length))) }
            }
            guard errno == ENOMEM else { return [] }
        }
        return []
    }

    /// The `RTM_IFINFO2` messages in a routing table listing. Each is read where it lies, whatever its alignment,
    /// and only when the whole of it is inside what was read.
    static func parse(_ bytes: UnsafeRawBufferPointer) -> [NetworkSnapshot.Interface] {
        var found: [NetworkSnapshot.Interface] = []
        var offset = 0
        while offset + MemoryLayout<if_msghdr>.size <= bytes.count {
            let header = bytes.loadUnaligned(fromByteOffset: offset, as: if_msghdr.self)
            let length = Int(header.ifm_msglen)
            guard length > 0, offset + length <= bytes.count else { break }
            if Int32(header.ifm_type) == RTM_IFINFO2, length >= MemoryLayout<if_msghdr2>.size {
                let message = bytes.loadUnaligned(fromByteOffset: offset, as: if_msghdr2.self)
                if message.ifm_flags & IFF_LOOPBACK == 0, let name = name(of: UInt32(message.ifm_index)) {
                    found.append(NetworkSnapshot.Interface(name: name, received: message.ifm_data.ifi_ibytes,
                                                           sent: message.ifm_data.ifi_obytes,
                                                           isUp: message.ifm_flags & IFF_UP != 0))
                }
            }
            offset += length
        }
        return found
    }

    private static func name(of index: UInt32) -> String? {
        var buffer = [CChar](repeating: 0, count: Int(IF_NAMESIZE) + 1)
        guard if_indextoname(index, &buffer) != nil else { return nil }
        return String(decoding: buffer.prefix { $0 != 0 }.map { UInt8(bitPattern: $0) }, as: UTF8.self)
    }
}
