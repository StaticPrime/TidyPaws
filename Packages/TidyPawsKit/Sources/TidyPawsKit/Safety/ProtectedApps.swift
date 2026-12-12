import Foundation

/// Apps whose files TidyPaws' rules leave alone: security tools, VPNs and firewalls (password managers and wallets are
/// on the never-touch list). What they keep may be what keeps the Mac safe, and they look after their own files.
/// Uninstalling one of them still shows all of its files.
public enum ProtectedApps {
    /// Bundle IDs start with these.
    static let prefixes = [
        "com.avg.", "com.avast.", "com.eset.", "com.mcafee.", "com.symantec.", "com.norton.", "com.f-secure.",
        "com.webroot.", "com.malwarebytes.", "com.bitdefender.", "com.sophos.", "com.crowdstrike.", "com.sentinelone.",
        "com.kaspersky.", "com.trendmicro.", "com.intego.", "com.objective-see.", "at.obdev.", "com.radiosilenceapp.",
        "com.nordvpn.", "com.expressvpn.", "ch.proton.", "ch.protonvpn.", "io.tailscale.", "net.mullvad.",
        "com.wireguard.", "com.surfshark.", "com.privateinternetaccess.", "com.tunnelbear.", "net.tunnelblick.",
        "com.zerotier.", "net.openvpn.", "org.openvpn.", "com.cloudflare.", "com.cisco.", "com.paloaltonetworks.",
        "com.zscaler.", "com.jamf.", "com.kandji.", "com.microsoft.wdav", "com.microsoft.defender",
    ]
    /// Folder names hold these.
    static let words = [
        "malwarebytes", "kaspersky", "bitdefender", "sophos", "crowdstrike", "sentinelone", "nordvpn", "expressvpn",
        "protonvpn", "proton vpn", "tailscale", "mullvad", "wireguard", "littlesnitch", "little snitch", "objective-see",
        "surfshark", "tunnelblick", "globalprotect", "anyconnect", "norton", "intego", "trend micro", "trendmicro",
        "webroot", "clamxav", "avast", "zscaler", "microsoft defender",
    ]
    /// Folder names that are exactly these.
    static let names: Set<String> = ["avg", "eset", "lulu", "mcafee", "blockblock", "knockknock", "oversight"]

    /// Whether an item named `name` (a folder named after its app, usually) belongs to one of these apps.
    public static func protects(_ name: String) -> Bool {
        let lower = name.lowercased()
        return names.contains(lower) || prefixes.contains { lower.hasPrefix($0) } || words.contains { lower.contains($0) }
    }
}
