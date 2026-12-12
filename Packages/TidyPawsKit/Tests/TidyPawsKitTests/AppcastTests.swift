import Foundation
import Testing
@testable import TidyPawsKit

/// Reading Sparkle feeds and choosing the release that applies to this Mac.
struct AppcastTests {
    /// A pretend app's feed: a beta, a release for a macOS that doesn't exist yet, the newest release for Apple
    /// silicon on macOS 14 and later (with a delta patch beside it), an older release that writes its version on its
    /// enclosure as older feeds do, and an item with no version at all.
    static let feed = Data("""
    <?xml version="1.0" encoding="utf-8"?>
    <rss version="2.0" xmlns:sparkle="http://www.andymatuschak.org/xml-namespaces/sparkle" xmlns:dc="http://purl.org/dc/elements/1.1/">
      <channel>
        <title>Pretend App</title>
        <item>
          <title>Version 2.1 beta</title>
          <sparkle:version>2100</sparkle:version>
          <sparkle:shortVersionString>2.1b1</sparkle:shortVersionString>
          <sparkle:channel>beta</sparkle:channel>
          <enclosure url="https://example.com/PretendApp-2.1b1.zip" length="2100" type="application/octet-stream" sparkle:edSignature="beta=="/>
        </item>
        <item>
          <title>Version 3.0</title>
          <sparkle:version>3000</sparkle:version>
          <sparkle:shortVersionString>3.0</sparkle:shortVersionString>
          <sparkle:minimumSystemVersion>99.0</sparkle:minimumSystemVersion>
          <enclosure url="https://example.com/PretendApp-3.0.zip" length="3000" type="application/octet-stream" sparkle:edSignature="three=="/>
        </item>
        <item>
          <title>Version 2.0</title>
          <link>https://example.com/pretend-app</link>
          <sparkle:version>2000</sparkle:version>
          <sparkle:shortVersionString>2.0</sparkle:shortVersionString>
          <sparkle:minimumSystemVersion>14.0</sparkle:minimumSystemVersion>
          <sparkle:hardwareRequirements>arm64</sparkle:hardwareRequirements>
          <sparkle:releaseNotesLink xml:lang="de">https://example.com/notes/2.0-de.html</sparkle:releaseNotesLink>
          <sparkle:releaseNotesLink>https://example.com/notes/2.0.html</sparkle:releaseNotesLink>
          <description><![CDATA[<h2>New</h2><p>Faster & smaller</p>]]></description>
          <enclosure url="https://example.com/PretendApp-2.0.dmg" length="2000" type="application/octet-stream" sparkle:edSignature="two=="/>
          <sparkle:deltas>
            <enclosure url="https://example.com/PretendApp-1900-2000.delta" sparkle:version="2000" sparkle:deltaFrom="1900" length="10" type="application/octet-stream" sparkle:edSignature="delta=="/>
          </sparkle:deltas>
        </item>
        <item>
          <title>Version 1.9</title>
          <description><![CDATA[<p>Fixes</p>]]></description>
          <enclosure url="https://example.com/PretendApp-1.9.zip" sparkle:version="1900" sparkle:shortVersionString="1.9" length="1900" type="application/octet-stream" sparkle:dsaSignature="MC0CFQ=="/>
        </item>
        <item>
          <title>No version</title>
          <enclosure url="https://example.com/whatever.zip" length="1"/>
        </item>
      </channel>
    </rss>
    """.utf8)

    @Test("every item with a version is read, and one without is left out, as Sparkle leaves it out")
    func items() throws {
        let appcast = try Appcast.parse(Self.feed)
        #expect(appcast.items.map(\.version) == ["2100", "3000", "2000", "1900"])
        #expect(appcast.items.map(\.displayVersion) == ["2.1b1", "3.0", "2.0", "1.9"])
        #expect(appcast.items[0].channel == "beta")
        #expect(appcast.items[1].minimumSystemVersion == "99.0")
    }

    @Test("an item's own enclosure is its download, not a delta patch inside sparkle:deltas")
    func enclosure() throws {
        let item = try #require(Appcast.parse(Self.feed).items.first { $0.version == "2000" })
        #expect(item.downloadURL == URL(string: "https://example.com/PretendApp-2.0.dmg"))
        #expect(item.length == 2000)
        #expect(item.edSignature == "two==")
        #expect(!item.hasDSASignature)
        #expect(item.hardwareRequirements == ["arm64"])
        #expect(item.link == URL(string: "https://example.com/pretend-app"))
    }

    @Test("release notes: a link in no particular language first, then the item's own text")
    func releaseNotes() throws {
        let items = try Appcast.parse(Self.feed).items
        #expect(items[2].releaseNotes == .link(URL(string: "https://example.com/notes/2.0.html")!))
        #expect(items[3].releaseNotes == .text("<p>Fixes</p>", format: .html))
        #expect(items[0].releaseNotes == nil)
    }

    @Test("an older feed's version on its enclosure is read, and a DSA-only signature noted")
    func olderFeed() throws {
        let item = try #require(Appcast.parse(Self.feed).items.last)
        #expect(item.version == "1900" && item.shortVersion == "1.9")
        #expect(item.edSignature == nil && item.hasDSASignature)
    }

    @Test("the newest release that applies: default channel, this macOS, this Mac's processor")
    func newest() throws {
        let appcast = try Appcast.parse(Self.feed)
        #expect(appcast.newest(system: "15.1", isAppleSilicon: true)?.version == "2000")
        #expect(appcast.newest(system: "15.1", isAppleSilicon: false)?.version == "1900", "2.0 needs Apple silicon")
        #expect(appcast.newest(system: "13.6.1", isAppleSilicon: true)?.version == "1900", "2.0 needs macOS 14")
        #expect(appcast.newest(system: "14.0.0", isAppleSilicon: true)?.version == "2000")
    }

    @Test("the newest is chosen by version, not by the feed's order")
    func order() {
        let appcast = Appcast(items: [AppcastItem(version: "1.2"), AppcastItem(version: "1.10"), AppcastItem(version: "1.9")])
        #expect(appcast.newest(system: "15.0", isAppleSilicon: true)?.version == "1.10")
    }

    @Test("a release for another system, or newer than macOS allows, doesn't apply")
    func otherSystems() {
        #expect(!AppcastItem(version: "2", os: "windows").applies(system: "15.0", isAppleSilicon: true))
        #expect(AppcastItem(version: "2", os: "macos").applies(system: "15.0", isAppleSilicon: true))
        #expect(!AppcastItem(version: "2", maximumSystemVersion: "14.9").applies(system: "15.0", isAppleSilicon: true))
    }

    @Test("a feed that names Sparkle's namespace with another prefix still reads")
    func otherPrefix() throws {
        let data = Data("""
        <rss version="2.0" xmlns:sp="http://www.andymatuschak.org/xml-namespaces/sparkle"><channel><item>
        <sp:version>42</sp:version><sp:shortVersionString>4.2</sp:shortVersionString>
        <description sp:format="markdown">**New**</description>
        <enclosure url="https://example.com/a.zip" length="5" sp:edSignature="sig==" sp:installationType="package"/>
        </item></channel></rss>
        """.utf8)
        let item = try #require(Appcast.parse(data).items.first)
        #expect(item.version == "42" && item.shortVersion == "4.2")
        #expect(item.edSignature == "sig==")
        #expect(item.installationType == "package")
        #expect(item.releaseNotes == .text("**New**", format: .markdown))
    }

    @Test("what isn't a feed is an error, not an empty feed")
    func unreadable() {
        #expect(throws: Appcast.Problem.self) { try Appcast.parse(Data("<rss><channel><item>".utf8)) }
        #expect(throws: Appcast.Problem.self) { try Appcast.parse(Data("{\"json\": true}".utf8)) }
    }

    @Test("only addresses on the web are kept: a file or script link is dropped")
    func addresses() throws {
        let data = Data("""
        <rss xmlns:sparkle="http://www.andymatuschak.org/xml-namespaces/sparkle"><channel><item>
        <sparkle:version>2</sparkle:version><sparkle:releaseNotesLink>file:///etc/passwd</sparkle:releaseNotesLink>
        <enclosure url="javascript:alert(1)" length="1"/></item></channel></rss>
        """.utf8)
        let item = try #require(Appcast.parse(data).items.first)
        #expect(item.downloadURL == nil)
        #expect(item.releaseNotes == nil)
    }

    @Test("an app's feed is read from its Info.plist only when it's https, with its EdDSA key when the key is one")
    func sparkleFeed() {
        let key = Data(repeating: 7, count: 32).base64EncodedString()
        let feed = SparkleFeed.read(info: ["SUFeedURL": " https://example.com/appcast.xml ", "SUPublicEDKey": key])
        #expect(feed == SparkleFeed(url: URL(string: "https://example.com/appcast.xml")!, publicEDKey: key))
        #expect(SparkleFeed.read(info: ["SUFeedURL": "http://example.com/appcast.xml"]) == nil)
        #expect(SparkleFeed.read(info: ["CFBundleIdentifier": "com.example"]) == nil)
        #expect(SparkleFeed.read(info: ["SUFeedURL": "https://example.com/a.xml", "SUPublicEDKey": "short"])?.publicEDKey == nil)
    }
}
