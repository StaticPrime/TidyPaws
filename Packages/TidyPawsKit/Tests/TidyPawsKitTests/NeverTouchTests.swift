import Foundation
import Testing
@testable import TidyPawsKit

@Suite("What TidyPaws never touches")
struct NeverTouchTests {
    let home = "/Users/pug"
    var list: NeverTouch { NeverTouch(home: home, appBundles: ["/Applications/TidyPaws.app"]) }

    @Test("macOS's own files, whatever a rule says")
    func system() {
        for path in ["/System", "/System/Library/CoreServices/Finder.app", "/usr/bin/true", "/bin/sh", "/sbin/mount",
                     "/private/var/db/diagnostics/Persist", "/var/db/uuidtext", "/Library/Apple/System/x",
                     "/Library/Keychains/System.keychain"] {
            #expect(list.reason(for: path) == NeverTouch.systemReason, "\(path)")
        }
    }

    @Test("What people install in /usr/local is theirs, but GuardDog's command is GuardDog's")
    func usrLocal() {
        #expect(list.reason(for: "/usr/local/share/old-thing") == nil)
        #expect(list.reason(for: "/usr/local") == NeverTouch.folderReason)
        #expect(list.reason(for: "/usr/local/bin") == NeverTouch.folderReason)
        #expect(list.reason(for: "/usr/local/bin/guarddog") == NeverTouch.puggleReason)
        #expect(list.reason(for: "/usr/libexec/x") == NeverTouch.systemReason)
    }

    @Test("The folders a Mac is organised around stay, though what's in them may go")
    func folders() {
        for path in [home, "\(home)/Library", "\(home)/Library/Caches", "\(home)/Documents", "\(home)/Downloads", "/",
                     "/Applications", "/Users", "/Users/someone", "/Volumes/Backup", "/private/var/folders"] {
            #expect(list.reason(for: path) == NeverTouch.folderReason, "\(path)")
        }
        #expect(list.reason(for: "\(home)/Library/Caches/com.example.app") == nil)
        #expect(list.reason(for: "\(home)/Downloads/installer.dmg") == nil)
        #expect(!list.protectsEverything(in: "\(home)/Library/Caches"))
    }

    @Test("Passwords, keys and personal records")
    func secretsAndRecords() {
        for path in ["\(home)/.ssh/id_ed25519", "\(home)/.ssh", "\(home)/Library/Keychains/login.keychain-db",
                     "\(home)/.aws/credentials", "\(home)/.netrc", "\(home)/.claude.json", "\(home)/.codex/auth.json",
                     "\(home)/Library/Application Support/1Password/data", "\(home)/Library/Caches/com.bitwarden.desktop",
                     "\(home)/Library/Application Support/Exodus/exodus.wallet"] {
            #expect(list.reason(for: path) == NeverTouch.secretsReason, "\(path)")
        }
        for path in ["\(home)/Library/Mail/V10/x", "\(home)/Library/Messages/chat.db", "\(home)/.claude/projects/a.jsonl"] {
            #expect(list.reason(for: path) == NeverTouch.recordsReason, "\(path)")
        }
        #expect(list.protectsEverything(in: "\(home)/.ssh"))
        #expect(list.protectsEverything(in: "\(home)/Library/Mail"))
    }

    @Test("PuggleSoft's apps, TidyPaws itself, and libraries only their app should change")
    func puggleSoftAndLibraries() {
        for path in ["\(home)/Library/Caches/com.pugglesoft.HealthyPaws", "\(home)/Library/Application Support/GuardDog/x",
                     "\(home)/Library/Group Containers/PNQZ3UU9R9.com.pugglesoft.PMail/x", "/Applications/TidyPaws.app",
                     "/Applications/TidyPaws.app/Contents/MacOS/TidyPaws"] {
            #expect(list.reason(for: path) == NeverTouch.puggleReason, "\(path)")
        }
        #expect(list.reason(for: "\(home)/Pictures/Photos Library.photoslibrary/database/Photos.sqlite")
            == NeverTouch.libraryReason)
        #expect(list.reason(for: "/Volumes/Backup/Backups.backupdb/x") == NeverTouch.backupReason)
        #expect(list.reason(for: "/Volumes/Work/.DocumentRevisions-V100") == NeverTouch.backupReason)
    }

    @Test("Only plain, full paths")
    func plainPaths() {
        for path in ["Library/Caches/x", "\(home)/Library/Caches/../../.ssh", "\(home)//.ssh", "\(home)/./x", ""] {
            #expect(list.reason(for: path) == NeverTouch.pathReason, "\(path)")
        }
    }

    @Test("Paths are compared the one way")
    func canonical() {
        #expect(NeverTouch.canonical("/var/folders/ab/T/x") == "/private/var/folders/ab/T/x")
        #expect(NeverTouch.canonical("/tmp") == "/private/tmp")
        #expect(NeverTouch.canonical("/System/Volumes/Data/Users/pug/") == "/Users/pug")
        #expect(NeverTouch.canonical("/variable/x") == "/variable/x")
        #expect(list.reason(for: "/System/Volumes/Data/Users/pug/.ssh/x") == NeverTouch.secretsReason)
    }
}

@Suite("Apps whose files the rules leave alone")
struct ProtectedAppsTests {
    @Test("Security tools, VPNs and firewalls, by bundle ID or name")
    func protected() {
        for name in ["com.avg.hub.alpha", "com.malwarebytes.mbam.frontend", "Malwarebytes", "io.tailscale.ipn.macsys",
                     "at.obdev.littlesnitch", "LuLu", "AVG", "ch.protonvpn.mac", "NordVPN"] {
            #expect(ProtectedApps.protects(name), "\(name)")
        }
        for name in ["com.openai.codex", "com.microsoft.VSCode", "Google", "avgjs", "com.ave.thing"] {
            #expect(!ProtectedApps.protects(name), "\(name)")
        }
    }
}
