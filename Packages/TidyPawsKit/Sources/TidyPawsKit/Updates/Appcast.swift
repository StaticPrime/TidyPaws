import Foundation

/// What an app's Info.plist says about its Sparkle updates: where its feed is, and the key its updates are signed with.
public struct SparkleFeed: Codable, Sendable, Equatable, Hashable {
    /// The app's appcast, which TidyPaws asks for just as the app itself would, sending nothing about the Mac.
    public var url: URL
    /// The app's EdDSA (Ed25519) public key, in base64: every update's archive must be signed with its private half.
    /// Nil for apps that only have Sparkle's older DSA key, which TidyPaws doesn't check, so those are updated from
    /// inside the app.
    public var publicEDKey: String?

    public init(url: URL, publicEDKey: String? = nil) {
        self.url = url
        self.publicEDKey = publicEDKey
    }

    /// The feed an Info.plist names. Nil when it names none, or one that isn't https: a feed anyone on the network
    /// could read or change is one TidyPaws won't ask, and the app is matched to Homebrew's casks instead.
    public static func read(info: [String: Any]) -> SparkleFeed? {
        guard let text = (info["SUFeedURL"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines),
              let url = URL(string: text), url.scheme?.lowercased() == "https", url.host?.isEmpty == false else {
            return nil
        }
        let key = (info["SUPublicEDKey"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
        return SparkleFeed(url: url, publicEDKey: key.flatMap { isUsableKey($0) ? $0 : nil })
    }

    /// The feed the app at `path` names, from its Info.plist.
    public static func read(appAt path: String) -> SparkleFeed? {
        UpdatableApp.infoDictionary(path).flatMap { read(info: $0) }
    }

    /// Whether `key` is an Ed25519 public key in base64: 32 bytes.
    static func isUsableKey(_ key: String) -> Bool {
        Data(base64Encoded: key)?.count == 32
    }
}

/// How a release describes what's new.
public enum ReleaseNotes: Codable, Sendable, Equatable {
    /// A page to open.
    case link(URL)
    /// Text that came with the release, in the format its feed says.
    case text(String, format: TextFormat)

    public enum TextFormat: String, Codable, Sendable {
        case html, markdown, plain
    }
}

/// One release in an app's appcast: an `<item>` of its RSS feed.
public struct AppcastItem: Codable, Sendable, Equatable {
    public var title: String?
    /// `sparkle:version`, the release's build version, matching the app's `CFBundleVersion`. It's what's compared.
    public var version: String
    /// `sparkle:shortVersionString`, the version people see, matching the app's `CFBundleShortVersionString`.
    public var shortVersion: String?
    public var minimumSystemVersion: String?
    public var maximumSystemVersion: String?
    /// The release's channel ("beta"). Only releases without one are for everyone.
    public var channel: String?
    /// What the Mac must have: "arm64" for Apple silicon only.
    public var hardwareRequirements: [String]
    /// The operating system the download is for, when its feed says: "macos".
    public var os: String?
    /// The enclosure: the archive to download. Nil for a release that only tells people about itself.
    public var downloadURL: URL?
    /// The archive's size in bytes, as the feed gives it.
    public var length: Int64?
    /// The archive's EdDSA signature, in base64.
    public var edSignature: String?
    /// Whether the archive has only an older DSA signature, which TidyPaws doesn't check.
    public var hasDSASignature: Bool
    /// `sparkle:installationType`: "package" when the archive holds an installer package rather than the app.
    public var installationType: String?
    public var releaseNotes: ReleaseNotes?
    /// The item's web page.
    public var link: URL?

    public init(title: String? = nil, version: String, shortVersion: String? = nil, minimumSystemVersion: String? = nil,
                maximumSystemVersion: String? = nil, channel: String? = nil, hardwareRequirements: [String] = [],
                os: String? = nil, downloadURL: URL? = nil, length: Int64? = nil, edSignature: String? = nil,
                hasDSASignature: Bool = false, installationType: String? = nil, releaseNotes: ReleaseNotes? = nil,
                link: URL? = nil) {
        self.title = title
        self.version = version
        self.shortVersion = shortVersion
        self.minimumSystemVersion = minimumSystemVersion
        self.maximumSystemVersion = maximumSystemVersion
        self.channel = channel
        self.hardwareRequirements = hardwareRequirements
        self.os = os
        self.downloadURL = downloadURL
        self.length = length
        self.edSignature = edSignature
        self.hasDSASignature = hasDSASignature
        self.installationType = installationType
        self.releaseNotes = releaseNotes
        self.link = link
    }

    /// The version to show people.
    public var displayVersion: String { shortVersion ?? version }

    /// Whether the release is for everyone on a Mac running macOS `system`: in the default channel, for macOS, within
    /// its oldest and newest macOS, and, when it needs Apple silicon, on a Mac that has it.
    public func applies(system: String, isAppleSilicon: Bool) -> Bool {
        if let channel, !channel.isEmpty { return false }
        if let os, !os.isEmpty, os.lowercased() != "macos" { return false }
        if let minimumSystemVersion, VersionOrder.compare(system, minimumSystemVersion) == .orderedAscending {
            return false
        }
        if let maximumSystemVersion, VersionOrder.compare(system, maximumSystemVersion) == .orderedDescending {
            return false
        }
        if hardwareRequirements.contains(where: { $0.lowercased() == "arm64" }), !isAppleSilicon { return false }
        return true
    }
}

/// An app's Sparkle appcast: an RSS feed whose items are its releases, with what Sparkle needs in the `sparkle:`
/// namespace.
public struct Appcast: Codable, Sendable, Equatable {
    public var items: [AppcastItem]

    public init(items: [AppcastItem]) {
        self.items = items
    }

    /// The largest appcast TidyPaws reads. Real ones are well under a megabyte.
    public static let sizeLimit = 8 << 20

    public enum Problem: Error, Equatable, CustomStringConvertible {
        case unreadable(String)
        case tooLarge

        public var description: String {
            switch self {
            case .unreadable: "The app’s update feed couldn’t be read."
            case .tooLarge: "The app’s update feed is too large to be one."
            }
        }
    }

    /// The feed in `data`. Items without a version are left out, as Sparkle leaves them out.
    public static func parse(_ data: Data) throws -> Appcast {
        guard data.count <= sizeLimit else { throw Problem.tooLarge }
        let reader = AppcastReader()
        let parser = XMLParser(data: data)
        parser.shouldResolveExternalEntities = false
        parser.delegate = reader
        guard parser.parse() else {
            throw Problem.unreadable(parser.parserError?.localizedDescription ?? "Not an RSS feed.")
        }
        return Appcast(items: reader.items)
    }

    /// The newest release for everyone on a Mac running macOS `system`. Sparkle doesn't trust a feed's order, so
    /// neither does TidyPaws: every release that applies is compared.
    public func newest(system: String, isAppleSilicon: Bool) -> AppcastItem? {
        items.filter { $0.applies(system: system, isAppleSilicon: isAppleSilicon) }
            .max { VersionOrder.compare($0.version, $1.version) == .orderedAscending }
    }
}

/// Reads an appcast with Foundation's XML parser, which resolves no external entities. Namespace prefixes are read
/// from the feed's own declarations, so a feed that calls Sparkle's namespace something other than `sparkle:` still
/// reads.
final class AppcastReader: NSObject, XMLParserDelegate {
    static let sparkleNamespace = "http://www.andymatuschak.org/xml-namespaces/sparkle"

    private(set) var items: [AppcastItem] = []
    private var sparklePrefixes: Set<String> = ["sparkle"]
    private var path: [String] = []
    private var text = ""
    private var item: [String: String] = [:]
    private var enclosure: [String: String]?
    private var notesFormat: String?
    private var notesLanguage: String?
    private var notesLinks: [(link: String, language: String?)] = []

    /// A name with Sparkle's prefix as `sparkle:`, whatever prefix the feed gave it.
    private func normalized(_ name: String) -> String {
        guard let colon = name.firstIndex(of: ":") else { return name }
        let prefix = String(name[..<colon])
        return sparklePrefixes.contains(prefix) ? "sparkle:" + name[name.index(after: colon)...] : name
    }

    func parser(_ parser: XMLParser, didStartElement elementName: String, namespaceURI: String?,
                qualifiedName: String?, attributes: [String: String] = [:]) {
        for (key, value) in attributes where key.hasPrefix("xmlns:") && value == Self.sparkleNamespace {
            sparklePrefixes.insert(String(key.dropFirst("xmlns:".count)))
        }
        let name = normalized(elementName)
        let parent = path.last
        path.append(name)
        text = ""
        if name == "item" {
            item = [:]
            enclosure = nil
            notesFormat = nil
            notesLinks = []
        } else if name == "enclosure", parent == "item", enclosure == nil {
            // Only the item's own enclosure: those inside `sparkle:deltas` are patches to other versions.
            var read: [String: String] = [:]
            for (key, value) in attributes { read[normalized(key)] = value }
            enclosure = read
        } else if name == "description", parent == "item" {
            notesFormat = attributes.first { normalized($0.key) == "sparkle:format" }?.value
        } else if name == "sparkle:releaseNotesLink", parent == "item" {
            notesLanguage = attributes["xml:lang"].flatMap { $0.isEmpty ? nil : $0 }
        }
    }

    func parser(_ parser: XMLParser, foundCharacters string: String) {
        text += string
    }

    func parser(_ parser: XMLParser, foundCDATA CDATABlock: Data) {
        text += String(decoding: CDATABlock, as: UTF8.self)
    }

    func parser(_ parser: XMLParser, didEndElement elementName: String, namespaceURI: String?,
                qualifiedName: String?) {
        let name = normalized(elementName)
        path.removeLast()
        let value = text.trimmingCharacters(in: .whitespacesAndNewlines)
        defer { text = "" }
        if name == "item" {
            if let finished = finishedItem() { items.append(finished) }
            return
        }
        guard path.last == "item" else { return }
        switch name {
        case "title", "link", "description", "sparkle:version", "sparkle:shortVersionString",
             "sparkle:minimumSystemVersion", "sparkle:maximumSystemVersion", "sparkle:channel",
             "sparkle:hardwareRequirements", "sparkle:fullReleaseNotesLink":
            item[name] = value
        case "sparkle:releaseNotesLink":
            notesLinks.append((value, notesLanguage))
        default:
            break
        }
    }

    /// The item just read, with what its enclosure says where its elements don't: older feeds put the version there.
    private func finishedItem() -> AppcastItem? {
        func field(_ name: String) -> String? {
            let value = item[name] ?? enclosure?[name]
            return value.flatMap { $0.isEmpty ? nil : $0 }
        }
        guard let version = field("sparkle:version") else { return nil }
        let link = item["link"].flatMap(Self.webURL)
        let length = enclosure?["length"].flatMap { Int64($0.trimmingCharacters(in: .whitespaces)) }
        return AppcastItem(
            title: item["title"].flatMap { $0.isEmpty ? nil : $0 }, version: version,
            shortVersion: field("sparkle:shortVersionString"),
            minimumSystemVersion: item["sparkle:minimumSystemVersion"].flatMap { $0.isEmpty ? nil : $0 },
            maximumSystemVersion: item["sparkle:maximumSystemVersion"].flatMap { $0.isEmpty ? nil : $0 },
            channel: item["sparkle:channel"].flatMap { $0.isEmpty ? nil : $0 },
            hardwareRequirements: (item["sparkle:hardwareRequirements"] ?? "")
                .split(whereSeparator: { $0 == "," || $0.isWhitespace }).map(String.init),
            os: enclosure?["sparkle:os"], downloadURL: enclosure?["url"].flatMap(Self.webURL),
            length: length.flatMap { $0 > 0 ? $0 : nil },
            edSignature: enclosure?["sparkle:edSignature"].flatMap { $0.isEmpty ? nil : $0 },
            hasDSASignature: enclosure?["sparkle:dsaSignature"].map { !$0.isEmpty } ?? false,
            installationType: enclosure?["sparkle:installationType"], releaseNotes: releaseNotes(), link: link)
    }

    /// A link to release notes in no particular language first, as that's the one for everyone; then the notes in
    /// the item itself; then the full notes.
    private func releaseNotes() -> ReleaseNotes? {
        let links = notesLinks.filter { $0.language == nil } + notesLinks.filter { $0.language != nil }
        if let url = links.lazy.compactMap({ Self.webURL($0.link) }).first { return .link(url) }
        if let description = item["description"], !description.isEmpty {
            let format: ReleaseNotes.TextFormat = switch (notesFormat ?? "").lowercased() {
            case "markdown": .markdown
            case "plain-text", "plain": .plain
            default: .html
            }
            return .text(description, format: format)
        }
        if let full = item["sparkle:fullReleaseNotesLink"].flatMap(Self.webURL) { return .link(full) }
        return nil
    }

    /// An http or https address; anything else (a file, a script) is no address to give people or to download from.
    static func webURL(_ text: String) -> URL? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let url = URL(string: trimmed), let scheme = url.scheme?.lowercased(),
              scheme == "https" || scheme == "http",
              url.host?.isEmpty == false else { return nil }
        return url
    }
}
