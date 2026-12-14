# TidyPaws' rules

Everything TidyPaws offers to remove comes from a rule, or from something you picked yourself. The rules are JSON files
in [`Packages/TidyPawsKit/Sources/TidyPawsKit/Resources/Rules`](Packages/TidyPawsKit/Sources/TidyPawsKit/Resources/Rules).
Anyone can read them, and anyone can suggest a new one or a fix with a pull request. This page explains how to write a
rule, what TidyPaws checks before it uses one, and how to test it.

## A rule

```json
{
  "id": "user-logs",
  "tool": "systemJunk",
  "title": "App logs",
  "description": "Records apps keep of what they did, for tracking down problems. Only logs nothing has written to for 30 days are offered; apps start new ones as they need them.",
  "paths": ["~/Library/Logs/*"],
  "exclude": ["DiagnosticReports", "CoreSimulator"],
  "scope": "contents",
  "olderThanDays": 30,
  "regenerable": true,
  "autoSelect": true,
  "removal": "delete",
  "notes": "Crash reports have their own rule; the Simulator’s logs belong with Developer Junk."
}
```

Each file holds `{ "rules": [ … ] }`. Only the first five fields are required. Anything left out takes the careful
choice: the item isn't regenerable, isn't ticked to begin with, and goes to the Trash.

| Field | What it means |
|---|---|
| `id` | Lowercase words joined by hyphens, unique across all the rules. |
| `tool` | The tool that offers it: `systemJunk`, `developerJunk`, `aiClutter`, `mailAttachments` or `trashBins`. |
| `title` | What people see in the list, such as "App logs". |
| `description` | What it is and what removing it does, in a sentence or two. It's also the answer to "What's this?", so write it for someone who has never heard of it. |
| `paths` | Where it lives. Each is a full path starting with `~/` (the home folder), `$TMPDIR/` (the person's temporary folder), `$CACHEDIR/` (their cache folder in `/var/folders`) or `/`. `$UID` anywhere in it is the person's user number, as in a drive's `/Volumes/*/.Trashes/$UID`. A part of a path may use `*`, `?` and `[…]`, which never match a name starting with a dot unless the pattern does. Each match is one item in the list. |
| `exclude` | Names of matched items to leave alone. They may use `*` and `?` too. |
| `scope` | `item` (the default): each match goes whole. `contents`: what's inside each matched folder goes, and the folder stays, because its app may expect it to be there. |
| `olderThanDays` | Only what hasn't changed for this many days. With `contents`, each file is judged by its own date; with `item`, an item counts only when nothing in it is newer. |
| `regenerable` | `true` when apps make it again by themselves when they need it, so removing it loses nothing but time. |
| `autoSelect` | `true` to tick it to begin with. Only for what's regenerable and low risk. |
| `needsAdmin` | `true` when only an administrator may remove it. macOS asks for an administrator's password once for everything ticked that needs one (see below). |
| `removal` | `delete`, only for what's regenerable; `trash` (the default), from where Activity can put it back; `erase`, which deletes for good and is only for what's already in a Trash; or `command`, where the tool it belongs to removes it with its own command (see below). |
| `command` | For `command` rules only: which of the tools' own clean-ups finds and removes it (see below). |
| `ownerFromName` | `true` when each matched item is named after the app it belongs to, by its bundle ID, like `~/Library/Caches/com.example.App`, or `~/Library/Preferences/com.example.App.plist` (`.plist`, and the Mac's own identifier per-Mac preferences end with, don't count). That app has to quit before its item is removed. |
| `owners` | Bundle IDs of apps that have to quit first. |
| `app` | The bundle ID of the app everything the rule finds belongs to, such as `com.apple.dt.Xcode`. That app has to quit first, and each item shows its name and icon: "Xcode · MyProject-abcd". A rule with one path and no wildcards shows the app's name alone. |
| `label` | What each item is called before its own name, for what belongs to a tool that isn't an app: with `"label": "Gradle"`, `~/.gradle/caches/modules-2` shows as "Gradle · modules-2". A rule with one path and no wildcards shows the label alone. |
| `nameFrom` | `{ "file": "Info.plist", "key": "Device Name" }`: each item is named from a value in a property list inside it, for items whose names on disk mean nothing to people, such as iPhone backups. Without it, or when the value isn't there, the name on disk is used. |
| `condition` | What has to be true of each matched item besides where it is, checked when scanning and again just before it goes: `brokenPropertyList`, a property list TidyPaws can read but that doesn't make sense; or `missingProgram`, a launch agent whose program, by its full path, is gone. Each is written in [`RuleCondition.swift`](Packages/TidyPawsKit/Sources/TidyPawsKit/Rules/RuleCondition.swift), and a rule with one takes whole items. |
| `search` | Where else its items are, for what can be kept anywhere, found by looking rather than by path: `xcodeBuildFolders`, Xcode's build folders kept outside its usual place, in the folder Xcode's settings name instead or among the person's own files (never in Library, Applications or what's hidden), where a project's settings or `xcodebuild -derivedDataPath` put them. Only a folder holding nothing but what Xcode makes, with the `info.plist` naming its project, is one. What a search finds is checked again just before it goes. Each is written in [`RuleSearch.swift`](Packages/TidyPawsKit/Sources/TidyPawsKit/Rules/RuleSearch.swift), and a rule with one takes whole items itself. |
| `notes` | Anything a reviewer of the rule should know: why something is excluded, where you checked what an item holds. |
| `symbol` | The [SF Symbol](https://developer.apple.com/sf-symbols/) shown beside it in TidyPaws, such as `shippingbox.fill`. One available in macOS 14. |

## Tools that clean up after themselves

Some things only their own tool should remove, because it keeps them in a way only it understands: Xcode's
simulator systems, Homebrew's old versions, Go's read-only modules, pnpm's linked store, Ollama's shared model files,
Docker's build cache inside its disk. For those, a rule's `removal` is `command`, and its `command` names one of
the clean-ups below. TidyPaws asks the tool what's there, shows each thing with its size, and when the person cleans,
runs the tool's own command for just what they ticked. Then it asks again, and what's no longer there is what was
freed.

A rule can only name one of these: what each runs is written in
[`DeveloperTools.swift`](Packages/TidyPawsKit/Sources/TidyPawsKit/Commands/DeveloperTools.swift) and
[`DeveloperToolsStores.swift`](Packages/TidyPawsKit/Sources/TidyPawsKit/Commands/DeveloperToolsStores.swift), so no rule can run
anything else. Each runs as the person, by its full path, never through a shell, with fixed arguments, a short fixed
environment, nothing to read and a time limit.

| `command` | Finds | Removes with |
|---|---|---|
| `simulator-runtimes` | Simulator systems `simctl runtime list` lists, but for the newest version of each platform | `simctl runtime delete <identifier>` |
| `unavailable-simulators` | Simulators `simctl list devices` says can't start, measured by TidyPaws | `simctl delete <identifier>` |
| `homebrew-cleanup` | Homebrew's old versions, the Ruby versions it ran on before, and its downloads, measured by TidyPaws without running Homebrew, and only when Homebrew is the person's own | `brew cleanup --prune=all`, with Homebrew's analytics and auto-update off |
| `go-module-cache` | Go's module cache, where `go env GOMODCACHE` says it is, measured by TidyPaws | `go clean -modcache`, with `GOTOOLCHAIN=local` and `GOPROXY=off` |
| `pnpm-store-prune` | The files in the store `pnpm store path` names that no project links to, counting only space they don't share with clones | `pnpm store prune`, with pnpm's update check off and Corepack offline |
| `ollama-models` | Each model in `~/.ollama/models/manifests`, with the files only it uses; nothing if any manifest can't be read | `ollama rm <model>`, only while Ollama is running |
| `docker-build-cache` | The build cache `docker system df` says no build is using, asked only of a Docker running on this Mac | `docker builder prune --all --force`, with `DOCKER_HOST` set to that Docker's socket |

A `command` rule's `paths` say where the tool keeps what it removes, for people reading the rule; TidyPaws doesn't look
there itself. Adding a clean-up means adding it to `DeveloperTools.swift`, with tests that use a pretend tool.

## What only an administrator may remove

A few things belong to macOS and every account on the Mac rather than to the person: the caches and logs in
`/Library` and `/private/var/log`. TidyPaws' Helper runs as the person and can't remove them. When some are ticked,
TidyPaws hands just those to `tidypaws-admin`, a small tool inside the app, and macOS asks for an administrator's
password once for the whole batch. Nothing runs as an administrator in the background, and nothing stays that way
afterwards.

`tidypaws-admin` doesn't trust the rules or the Helper. It has its own list of what it may remove, written in
[`AdminWork.swift`](Packages/TidyPawsKit/Sources/TidyPawsKit/Safety/AdminWork.swift), and it checks every item
against that list and the never-touch list again before deleting it. So a `needsAdmin` rule has to stay inside that
list: each of its paths has to be one of the list's patterns, with the same `scope`, at least the list's `exclude`
and at least its `olderThanDays`. A rule that isn't makes the rules file unreadable. Adding a place means adding it to
`AdminWork.swift`, with a test.

| Pattern | Takes | Leaves |
|---|---|---|
| `/Library/Caches/*` | What's inside each folder | `com.apple.*`, `ColorSync`, `Desktop Pictures` |
| `/Library/Logs/*` | What's inside each folder, untouched for 30 days | `DiagnosticReports`, `CrashReporter` |
| `/Library/Logs/DiagnosticReports/*` | Each report, untouched for 30 days | |
| `/private/var/log/*.gz`, `/private/var/log/*.bz2` | Each old compressed log, untouched for 7 days | Logs still being written |
| `/private/var/log/asl/*.asl` | Each old log store, untouched for 30 days | |

Uninstalling an app may also remove its files for every account, and the list has a second part for that, which no
rule may use: only the uninstaller and Leftovers ask, and only for what they found for an app being removed or gone. Each item is taken
whole, and Apple's own never are. A launch daemon among them is stopped with `launchctl bootout` before its file goes.

| Pattern | Leaves |
|---|---|
| `/Library/Application Support/*` | `Apple`, `Apple *`, `com.apple.*`, `CrashReporter` |
| `/Library/Caches/*` | `com.apple.*`, `ColorSync`, `Desktop Pictures` |
| `/Library/Preferences/*.plist` | `com.apple.*`, `.GlobalPreferences*` |
| `/Library/Logs/*` | `DiagnosticReports`, `CrashReporter`, `com.apple.*` |
| `/Library/Logs/DiagnosticReports/*` | |
| `/Library/LaunchAgents/*.plist`, `/Library/LaunchDaemons/*.plist`, `/Library/PrivilegedHelperTools/*` | `com.apple.*` |

It only ever deletes, never moves anything to the Trash, so `needsAdmin` rules are `regenerable` and use `delete`.
macOS's unified log (`/var/db/diagnostics`, `/var/db/uuidtext`) is never offered: `log erase` is the only safe way to
clear it, and macOS trims it by itself.

## What the uninstaller finds

The uninstaller doesn't use rules: what an app keeps is found from the app itself, strongest evidence first.

1. **The app's identity.** Files and folders named after its bundle ID, or after those of the helpers, extensions and
   services it carries inside, in the places macOS gives apps: Application Support, Caches, HTTPStorages, WebKit,
   Preferences (and ByHost), Saved Application State, Logs, Containers (only those macOS recorded as the app's), its
   app groups' Group Containers, its temporary and cache folders, and launch jobs named after it or that start a
   program inside it, with the helper tools they start. These are ticked to begin with.
2. **Homebrew's list.** The files each cask's `zap` and `uninstall` stanzas name, from
   [`casks.json`](Packages/TidyPawsKit/Sources/TidyPawsKit/Resources/Casks/casks.json), which
   [`Tools/make-cask-rules.swift`](Tools/make-cask-rules.swift) makes from Homebrew's catalog before a release. A path
   is kept only when its last part names something specific (at least three fixed characters, four with a wildcard),
   and never when it's Apple's. What another installed app's cask also names is offered but not ticked.
3. **The app's names.** Folders named like the app ("Visual Studio Code", "Code", the end of its bundle ID) are offered,
   never ticked: another app could share the name.

Whatever another installed app also lays claim to (its bundle IDs, app groups, names or cask paths) is left out, and
everything still has to pass the never-touch list and the Ignore List. Each item is found again, the same way, just
before it goes. The app goes first; if it can't be moved, nothing else is removed.

## What Leftovers finds

Leftovers doesn't use rules either. It looks for what's named after a bundle ID in the places apps keep things
(Application Support, Application Scripts, Caches, HTTPStorages, WebKit, Preferences and ByHost, Saved Application
State, Cookies, Logs, Containers, and `/Library`'s Application Support, Caches and Logs), and offers it, ticked, when:

- no app on the Mac has that bundle ID, nor carries a part that has it, nor comes from the same maker (the first two
  parts of the ID, such as `com.google`);
- Launch Services knows of no app with it anywhere else, such as on another drive;
- it isn't a framework or service many apps share (Sparkle, Squirrel, Crashlytics, Sentry and the like), macOS's own
  (`com.apple.*`, printing's `org.cups.*`, Shortcuts' `is.workflow.*`), a protected app's, or a tool a Tidy Up rule
  names in full;
- nothing in it has changed for 30 days, and nothing an installed app's uninstaller would find overlaps it.

Group and team prefixes come off first: `group.com.docker` and `2DC432GLL2.com.openai.sky` are read as `com.docker`
and `com.openai.sky`. `/Library/Preferences` isn't looked in, as macOS keeps its own settings there under names like
apps'. Privileged helpers in `/Library/PrivilegedHelperTools` whose bundle ID is left over are offered with the launch
daemons that start them, which are stopped before they're deleted. What Homebrew's lists name in your home folder for
apps that aren't installed is offered but never ticked, under the app it's named like when several lists name it.

When TidyPaws Helper notices an app has gone (the folders apps are in changed, the app isn't there, and no app with
its bundle ID is anywhere else), it finds what that app kept the way the uninstaller would, and offers that in
Leftovers under the app's name, even what changed lately. An app from the same maker doesn't keep those back: they
were found with the app itself. Everything is checked again, the same way, just before it goes.

## What TidyPaws checks

Before it uses any rule, TidyPaws checks all of them. If one file can't be read, or one rule breaks these, it uses
none and removes nothing:

- Every rule has an id, a title, a description and at least one path, and no id is used twice.
- Only a regenerable rule may be ticked to begin with, or deleted rather than moved to the Trash.
- A rule has a `command` exactly when its removal is `command`, and such a rule takes whole items and has no
  `exclude`, `olderThanDays`, `nameFrom` or `ownerFromName`, which its tool decides instead. A `command` that isn't
  one of TidyPaws' own clean-ups makes the rules file unreadable.
- A rule with a `condition` takes whole items, and a `condition` that isn't one of TidyPaws' own makes the rules
  file unreadable.
- A rule with a `search` takes whole items, without a `command` or an administrator, and a `search` that isn't one
  of TidyPaws' own makes the rules file unreadable.
- A rule that moves things to the Trash takes whole items. To empty a folder into the Trash, name what's in it with
  `/*`, so each item can be put back.
- A rule that erases is never ticked to begin with, takes whole items, and names only what's directly in the person's
  own Trash: `~/.Trash/…` or `…/.Trashes/$UID/…`. What's there is what the person threw away themselves; anything
  else that can't be put back is refused.
- Every path is a full path, and none steps outside itself with `..`.
- No path reaches somewhere TidyPaws never touches, or names one of the folders it keeps, such as `~/Library/Caches`
  itself.
- A `needsAdmin` rule stays inside what `tidypaws-admin` may remove (above).

When it scans, TidyPaws also leaves out anything on the never-touch list, links, items that are only in iCloud, items
macOS has locked, anything on the person's Ignore List, and the data of security apps and VPNs. Just before removing
something, it checks again that it's the same item it found, that it hasn't changed since the scan, that the rule still
matches it, and that its app isn't open.

## The never-touch list

[`NeverTouch.swift`](Packages/TidyPawsKit/Sources/TidyPawsKit/Safety/NeverTouch.swift) lists what TidyPaws never
removes, whatever a rule says: macOS itself, the folders a Mac is organised around (though what's in some may go),
passwords and keys, mail, messages and other personal records, Photos, Music and TV libraries, what Time Machine and
Spotlight keep, and other PuggleSoft apps' files. A rule can't change it.

## Writing a good rule

- **Look before you write.** Open the folder and check what's really in it on more than one Mac. Some "caches" hold
  things people would miss: Spotify keeps downloaded songs in its cache, and Gemini CLI keeps chats in a `tmp` folder.
- **Say where you checked** in `notes`, especially for anything regenerable.
- **When in doubt, don't tick it and don't delete it.** A rule that sends things to the Trash unticked is always safe
  to start with.
- **Leave other tools' work to them.** Developer tools' caches belong in Developer Junk. Where deleting the files is
  what the tool's own clean command does (npm, pip, CocoaPods), a plain rule is fine. Where the tool keeps them in a
  way only it understands (hard-linked stores, read-only files, disk images), use a `command` rule. Browser caches have
  a rule for each browser, with the browser as its `app`, so it has to be closed first.
- **Offer each thing once.** When a new rule takes something a broader rule would also find, such as one app's logs
  in `~/Library/Logs`, add its name to the broader rule's `exclude`. The tests fail when two rules offer the same item,
  or one offers something inside what another does.
- **Keep descriptions plain:** what it is, why it's there, and what happens when it's gone.

## Testing a rule

1. `swift test --package-path Packages/TidyPawsKit` checks every rule against the rules above and runs them on a
   pretend Mac.
2. A debug build's self-test does a dry run of every tool on your own Mac, prints what it would offer, and checks that
   looking changed nothing:
   `"TidyPaws Helper.app/Contents/MacOS/TidyPaws Helper" -TPSelfTest YES`
3. With TidyPaws installed, `tidypaws scan system-junk` shows the same list, with every item's path
   (`tidypaws tools` names the tools, and `tidypaws scan all` runs every one).

Check that everything it offers is what you meant, and that nothing you didn't mean is there.
