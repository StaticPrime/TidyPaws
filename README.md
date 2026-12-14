# TidyPaws

A free, open-source cleanup app for the Mac, from PuggleSoft. It finds the files your Mac doesn't need, such as caches,
old logs and what apps leave behind, and removes them safely.

[Download TidyPaws](https://github.com/StaticPrime/TidyPaws/releases/latest/download/TidyPaws.pkg), or read about it
at [pugglesoft.com](https://pugglesoft.com/tidypaws.html). It's free, and needs a Mac with Apple silicon and macOS 14
or later.

## What it does

- **Deep Clean** looks over the whole Mac at once: Tidy Up's five tools and Downloads, then Speed and your apps. **Clean**
  takes what's ticked in one go, which to begin with is only what apps make again by themselves, unfinished downloads
  and second copies of downloads, and it points to Speed's suggestions and apps you haven't opened for six months. It
  also says how your Mac stands, as the menu bar does, and how HealthyPaws, PuggleSoft's malware protection, is
  protecting it. Working with HealthyPaws, turned on in either app, lets Deep Clean start its Quick Scan. TidyPaws itself
  never looks for malware.
- **Tidy Up** looks with five tools at once, says how much space each thing would free, and you choose what goes:
  - **System Junk:** app caches (sandboxed apps' too, in their containers, once TidyPaws has Full Disk Access, and
    those macOS keeps for each app), the caches of Safari, Chrome, Firefox, Edge, Brave, Arc, Vivaldi, Opera and
    Chromium (once each is closed), logs nothing has written to for 30 days, crash reports older than 30 days, broken
    preferences and login items whose program is gone, updates apps' updaters left behind, iPhone and iPad software
    updates, and old iPhone and iPad backups (named after each device, and never ticked to begin with). The caches and
    logs macOS keeps for every account are offered too, never ticked, and macOS asks for an administrator's password
    once before they go.
  - **Developer Junk:** Xcode's build files and caches (build files kept in a project's folder or a folder Xcode's
    settings name too), old device support files, Simulator caches and logs, the
    caches of JetBrains editors and Visual Studio Code, and package caches of npm, Yarn, pnpm, pip, Poetry, CocoaPods,
    Swift packages, Cargo, Go and Gradle, and the Swift and Clang compilers' module cache. What a tool keeps in a way
    only it understands is removed by that tool: older simulator systems and simulators whose system is gone by
    Xcode's simctl, Homebrew's old versions by brew cleanup, Go's modules by go clean, pnpm's unused packages by pnpm
    store prune, and Docker's build cache, while Docker is running, by docker builder prune. Docker's images,
    containers and volumes are left to Docker. Xcode archives, simulator systems, Go's modules, Docker's build cache
    and Gradle's caches are listed but never ticked to begin with.
  - **AI Clutter:** the caches of AI apps such as ChatGPT, Claude, Cursor and Windsurf, the logs AI coding tools keep,
    and local AI models you downloaded, Hugging Face's and Ollama's included (Ollama's removed by ollama rm, since its
    models share files). Chats, settings, sign-ins and keys are never offered; models never ticked.
  - **Mail Attachments:** copies of attachments Apple Mail saved as you opened them. The attachments stay in your mail.
  - **Trash Bins:** what's in the Trash on this Mac and its drives. Emptying it can't be undone, so it's never ticked
    to begin with.
- **Speed** looks at what slows a Mac down, and changes nothing until you choose:
  - **Maintenance:** Flush DNS Cache, Reindex Spotlight, Speed Up Mail and Clear Quick Look Thumbnails, each saying
    when it helps. None is ticked; one is marked Suggested only when a check finds the problem it fixes, such as two
    test searches of Spotlight that each take over 3 seconds. Speed Up Mail checks Mail's index before it tidies it, and
    leaves a damaged one alone. Flushing DNS and reindexing Spotlight ask for an administrator's password, once for
    both.
  - **Login & Background Items:** what starts when you log in or your Mac starts, from your own and the Mac's launch
    agents and daemons, privileged helpers nothing starts any more, and what apps bring inside themselves, each with
    the app it belongs to and whether its program is still there. **Turn Off** stops one and keeps it from starting
    until you turn it on again; **Remove** stops it and moves it to the Trash, or, for what starts for everyone,
    deletes it after macOS asks for an administrator's password. What's inside an app is never edited, which would
    break its signature: it's turned on or off in System Settings. macOS's own are left out.
  - **Heavy Apps:** the apps using the most memory and processor right now, each with its helpers added in, to quit.
  - **Browser Tabs:** asks Safari, Chrome, Brave, Edge, Vivaldi and Chromium, only those that are open, for their tabs,
    and shows what each browser uses and the pages open in it more than once. The extra copies are ticked, to close;
    the tab showing in each window is never closed, and a tab that has moved to another page since is left open.
    Firefox and Arc can't be asked. Safari's pinned tabs show in every window, so there only tabs in the same window
    are compared.
  - **Time Machine Snapshots:** the snapshots Time Machine keeps on this Mac, to delete when you need the space now.
    Time Machine removes each after 24 hours, and macOS frees their space by itself when something needs it, so this
    is rarely needed. Your backups on the Time Machine disk aren't touched.
- **Applications** lists every app you installed, in Applications, your own Applications folder, Setapp's folder and
  Steam's games, with what each takes, what removing it frees, when you last opened it, where it came from (the App
  Store, Homebrew, Setapp, Steam) and who made it. Apps you haven't opened for six months, and apps made only for Intel
  Macs, have filters of their own.
  - **Uninstaller:** removes an app with everything it keeps around the Mac: its support files, containers, caches,
    preferences, logs, crash reports and the launch jobs that start its parts. They're found by the app's own bundle
    ID, those of what it carries inside, its app groups, and Homebrew's list of what each app leaves behind. Folders
    only named like the app are offered but never ticked, and what another installed app also uses is left out. The
    app is asked to quit first, its launch jobs are stopped, and what macOS let it do (such as use the camera) is
    forgotten with it. Everything goes to the Trash, where Activity can put it back, except what's kept for every
    account, which is deleted after macOS asks for an administrator's password once. An app that came in an installer
    package has macOS's receipt for it offered too, unticked: forgetting it, once the app is gone, lets the installer
    run afresh, and needs the same password.
  - **Reset** removes what an app keeps and leaves the app, so it starts afresh.
  - **Leftovers:** what apps you've already removed left behind, found by bundle IDs that no app on the Mac has, nor
    any app from the same maker, nor any app macOS knows of elsewhere; privileged helpers whose app is gone, with the
    launch daemons that start them; and installers in Downloads and on the Desktop for apps you have. What changed in
    the last month is left out, and what Homebrew's lists name for an app that's gone is offered but never ticked.
  - **When you remove an app** another way, by dragging it to the Trash, with Homebrew or from Launchpad, TidyPaws
    Helper notices and sends a notification asking whether to remove what it left behind. It removes nothing itself:
    what the app left waits in Leftovers until you choose Clean. You can turn this off in Settings.
  - **Updater:** newer versions of your apps. An app with a Sparkle feed is checked against that feed only, the way
    its own updater would; other apps are matched by name to Homebrew's public list of apps, which TidyPaws downloads
    whole at most once a day. For apps from the App Store, TidyPaws asks Apple's public App Store lookup which have
    newer versions (you can turn this off in Settings), and **Update in App Store** opens the app's page there, since
    only the App Store can install them. Apple answers for an app sold for iPhone and iPad too with the iPhone
    version, so those are left to the App Store's Updates page. Apps that update themselves are only opened. Before
    anything is opened, a download is checked against its developer's EdDSA signature or Homebrew's checksum, and the
    new copy must be signed by the same developer as the one installed, and notarized. It's staged beside the old one,
    swapped in while the app is closed, and the old copy goes to the Trash. Apps Homebrew installed are updated with
    `brew upgrade`, and installer packages, on their own or inside a zip or disk image, are handed to Installer once
    they're shown to come from the app's developer. Updates are checked only when you open the Updater or ask, and
    installed only when you choose.
  - PuggleSoft's apps, which remove themselves with Help ▸ Uninstall, and password managers are left alone.
- **Clutter** looks through your own files, in your home folder or any folder or drive you choose, and you pick what
  goes. Everything you pick goes to the Trash, and nothing is ticked except the leftovers of downloads. It never looks
  in Library, Applications, hidden folders or macOS's own folders, where apps keep what's theirs: an app's database or
  a virtual machine's disk looks like any big file, and removing it breaks the app. Those are for Tidy Up and
  Applications, which know what each thing there is. Duplicates and Similar Images also leave out projects kept with
  Git, whose files are kept on purpose, often several times over.
  - **Large & Old Files:** files and packages of 50 MB or more, grouped by kind, by size or by when you last opened
    them.
  - **Duplicates:** files with exactly the same bytes, found by size, then their first and last 4 KB, then a full
    SHA-256, which is remembered so the next look is quick. A file with several names counts once, and a copy that
    already shares its space with another frees nothing, which is said. One copy of each always stays: Smart Select
    keeps the one in the most sensible place, with the plainest name, or the oldest, and you can keep the newest or
    oldest instead. **Keep Both, Free the Space** leaves every copy where it is, with its own name, tags and dates,
    and has it share its bytes with the copy that stays, so the space is free straight away and nothing goes to the
    Trash. Before any copy goes, the one that stays is compared with it byte for byte.
  - **Similar Images:** pictures that look alike, such as retakes, edited copies and screenshots of the same thing,
    in sets with the one best to keep first: the sharpest, the one whose faces came out best, the best looking or the
    most detailed, and why. A Match menu says how alike they must be: identical, nearly identical or similar. A RAW
    file goes with its JPEG and a Live Photo's movie with its picture. The pictures are read by a separate Imaging
    service that macOS keeps in a sandbox, with no network and no way to open files itself: TidyPaws hands it each
    picture already open, read-only, and it works out Vision's description of how the picture looks, which is
    remembered so the next look is quick. Nothing that's only in iCloud is read, and the Photos library is left to
    Photos.
  - **Downloads:** what's piled up in Downloads, by the app that saved it: unfinished downloads and second copies of
    the same download (ticked to begin with), installers for apps you already have, archives you've opened, and old,
    large downloads.
  - A file two tools found, such as a large download, is counted once.
- **Space Map** shows what takes the space on a disk or in a folder, as bubbles and a list, one level at a time, with
  the disk's used, purgeable and free space. A file with several names counts once, a sparse file such as a virtual
  machine's disk counts as what it takes, and what's only in iCloud is kept apart. Starting at the Mac's own disk
  counts macOS's two halves once, and what couldn't be measured is named, as is the space macOS calls System Data.
  You can tick what's in a folder, but not the folders macOS needs, such as Library or Documents, and send it to the
  Trash.
- **Cloud Folders** says how much of iCloud Drive, Dropbox, Google Drive, OneDrive and Box is kept on this Mac, and
  lists the largest files that are. **Remove Downloads** frees their space and leaves them in iCloud Drive and on your
  other devices, to come back when you open them; anything set to Keep Downloaded is left. Other services' downloads
  are removed in Finder, which TidyPaws explains. A folder macOS kept after an account was signed out no longer syncs,
  and is shown as that. TidyPaws never signs in to anything.
- **Privacy** clears what Safari, Chrome, Firefox, Brave, Edge, Vivaldi, Opera, Arc and Dia keep of the websites you
  visit, profile by profile: history, the list of downloads, cookies, caches, site data, the last session and website
  icons. It also clears macOS's recent items, Finder's recent folders, Quick Look's thumbnails and its record of what
  you've downloaded. Each browser has to be quit first. Passwords, autofill, bookmarks, extensions, open tabs and sync
  data are never touched, and where a browser syncs its history, TidyPaws says it may come back from your other
  devices and how to clear it everywhere.
- **Tools** lists every tool in one place, to search, with when each last looked and the ones you star at the top.
- **The menu bar:** the broom opens a panel with how your Mac stands (Good, Needs a Tidy or Needs Attention), the next
  step worth taking and why, and a tile each for the startup disk, memory, the battery, the processor, the network,
  disk activity and the batteries of keyboards, mice and trackpads. A tile opens its details beside the panel: rings and
  charts of the last two minutes, the Trash, external drives to eject, and the apps using the most to quit. Apple's
  networkQuality speed test runs only when you click it. Alerts say when the startup disk runs low, the Trash grows past
  its limit, memory stays short, a device's battery runs low or a drive is almost full, at most once a day each, with
  Snooze; you choose which in Settings ▸ Menu Bar. They only say so: nothing is removed because of one.
- **What's this?** explains anything offered from the rule behind it. On a Mac with Apple Intelligence, **Explain More**
  has it put in plain words by the model on the Mac itself.
- **Open rules.** Everything TidyPaws offers to remove comes from a rule in
  [its rules](Packages/TidyPawsKit/Sources/TidyPawsKit/Resources/Rules), which anyone can read and suggest changes to.
  [RULES.md](RULES.md) explains them.
- **Careful removal.** Only what apps make again by themselves, what Privacy clears, and what's kept for every account
  (after macOS asks for an administrator's password) is deleted. Anything else goes to the Trash, and **Activity** can
  put it back. Just before removing anything, TidyPaws checks again that it's the same item it found,
  that it hasn't changed since, and that its app isn't open.
- **A never-touch list** that no rule, bug or request gets past: macOS itself, your documents, mail and messages,
  passwords and keys, Photos and Music libraries, Docker's disk of images and volumes, Time Machine, and other
  PuggleSoft apps' files.
- **Honest numbers.** The space shown is the space you get back. A copy that shares its data with another file (an APFS
  clone) frees nothing, so it isn't counted, and a file with several names is counted once. Where an app takes more
  than removing it frees, because it shares its space with a copy or a snapshot, both are shown.
- **Scheduled scans,** if you want them: every day, week or month, TidyPaws looks and sends a notification when
  there's 100 MB or more to clean up. It never cleans by itself. Nothing is removed until you choose Clean.
- **Activity** lists every clean-up, what it freed and what went to the Trash, and the apps the Updater updated.
- **Ignore List:** anything you never want offered again.

## What it won't do

Some cleaners offer things that do nothing useful, or can do harm. TidyPaws leaves them out on purpose:

- **Freeing up RAM.** macOS uses free memory as a cache and manages it well. "Freeing" it just makes apps slower.
- **Freeing purgeable space.** macOS frees it by itself when something needs the room. No app can make it do that.
- **Running maintenance scripts.** macOS 15 removed them.
- **Repairing permissions.** Apple stopped recommending it years ago, and resetting your home folder's permissions has
  locked people out of their own files.
- **Rebuilding Launch Services or resetting font caches.** Rebuilding Launch Services stops System Settings opening
  until a restart, and font caches only need resetting when fonts are really damaged.
- **Resetting macOS's record of background items.** It turns every one of them back on.
- **Removing languages from apps, or the Intel half of apps.** It breaks apps' signatures, and every update puts them
  back.
- **Removing deleted users' disk images.** Each holds the files of an account that was removed, kept on purpose by
  whoever removed it. TidyPaws won't move another person's files into your Trash, or delete them for good: Finder can,
  with an administrator's password, from /Users/Deleted Users.
- **Removing documents' old versions.** macOS keeps them in a store only it can read, so TidyPaws couldn't say how
  much removing them would free.
- **Thinning Time Machine's local snapshots.** macOS thins them by itself as soon as it needs the space. Speed deletes
  the ones you choose.
- **Deleting anything in the background.** TidyPaws only removes what you've seen and chosen.

## Privacy

TidyPaws looks at your files on your Mac, and nothing about them is sent anywhere. There are no accounts and no
analytics. Space Map and Cloud Folders read only names and sizes, and nothing that's only in the cloud is downloaded to
be looked at. Explain More uses Apple Intelligence's model on this Mac only, with nothing sent to Apple or anyone
else. Privacy opens browsers' databases only to count what it can clear, without changing them, and never reads your
passwords, autofill or cards. Browser Tabs asks only browsers that are open, once macOS has asked you, and reads only
each tab's address and title, never what's on the page. Deep Clean asks HealthyPaws, if it's on this Mac, how it's
protecting it, through macOS and nowhere else. It connects only to:

- GitHub, to look for new versions of itself;
- Apple's networkQuality servers, only when you click Test Speed in the menu bar;
- and, when you use the Updater: Homebrew's public list of apps (`formulae.brew.sh`), the same file for everyone, at
  most once a day; each app's own update feed, with the same plain request the app itself makes; Apple's public App
  Store lookup (`itunes.apple.com`), told the bundle IDs of your apps from the App Store and your Mac's region, but not
  your Apple ID, unless you turn it off in Settings ▸ General; and the download of an update you choose to install,
  from where its developer or Homebrew says it is.

## How it's put together

| Part | What it does |
|---|---|
| TidyPaws (`TidyPaws/`) | The window. It asks the Helper to do things and shows what the Helper says. |
| TidyPaws Helper (`Helper/`) | Runs the scans and clean-ups the window asks for, keeps the Activity record and the settings, and looks for new versions. It never removes anything by itself. It starts at login, or only while TidyPaws is in use, and shows a broom in the menu bar, with a panel of how the Mac is doing and the alerts you've chosen. |
| Imaging (`Imaging/`) | Reads pictures for Similar Images, in a sandbox with no network, from files the Helper hands it already open. It's inside the Helper. |
| UpdateInstaller (`UpdateInstaller/`) | Installs a new version of TidyPaws. |
| `tidypaws-admin` (`AdminTool/`) | Does what only an administrator may, after macOS has asked for an administrator's password: removes the caches macOS keeps for every account and an app's files for every account, flushes the DNS cache, reindexes Spotlight, deletes Time Machine snapshots, turns off or removes what starts for everyone, and forgets the receipts of packages whose apps are gone. It runs once for each piece of work, removes only what its own list allows, and is told only the names of tasks, never commands: it works out what each runs itself. It's in `TidyPaws.app/Contents/Helpers`. |
| `tidypaws` (`CommandLine/`) | Asks the Helper what a tool would clean, as a dry run. It never removes anything. It's in `TidyPaws.app/Contents/Helpers`. |
| `Packages/TidyPawsKit/` | What they share: the rules, the never-touch list, and the scanning and removal code. |

## Building

You need Xcode 27 and a team to sign with.

1. Put your team's ID in `Config/Signing.xcconfig` (see `Config/Debug.xcconfig`).
2. Open `TidyPaws.xcodeproj` and run, or use `Tools/dev-install.sh` to put the build in Applications.

Running the app registers TidyPaws Helper as a login item. To take that back:
`TidyPaws.app/Contents/MacOS/TidyPaws -TPUnregister YES`. macOS holds the Helper to the signature of the copy that
registered it, so a debug build and a release take turns badly: TidyPaws registers the Helper again when it doesn't
answer, the installer does so for everyone logged in (`TidyPaws -TPRefreshHelper YES`), and the Helper quits when
TidyPaws goes to the Trash.

### Tests

- `swift test --package-path Packages/TidyPawsKit` runs the package's tests. They build a pretend Mac in a temporary
  folder and clean that, never your own files.
- A debug build of the Helper does a dry run of every tool on your Mac, and checks that looking changed nothing:
  `"TidyPaws.app/Contents/Library/LoginItems/TidyPaws Helper.app/Contents/MacOS/TidyPaws Helper" -TPSelfTest YES`
- With TidyPaws installed, `TidyPaws.app/Contents/Helpers/tidypaws scan system-junk` lists what System Junk would
  clean, `tidypaws apps` lists every app, `tidypaws app "Visual Studio Code"` lists what uninstalling it would remove,
  `tidypaws leftovers` lists what apps no longer on the Mac left behind, `tidypaws updates` checks every app for a
  newer version (it goes online, and installs nothing), `tidypaws scan large-files duplicates similar-images downloads`
  lists what Clutter would offer, `tidypaws space /` measures the Mac's disk as Space Map does, `tidypaws cloud` measures the
  cloud folders, `tidypaws speed` lists what Speed would suggest and what starts by itself, `tidypaws scan privacy`
  lists what Privacy would clear, and `tidypaws help` lists the rest.

### Releasing

Run the tests first. `Tools/release.sh` then raises the version, tags it and pushes. The Release workflow builds, signs
and notarizes the installer and publishes it.

## Contributing

Contributions are welcome, and rules especially: see [RULES.md](RULES.md). Before your first pull request can be
merged, you'll be asked to agree to the PuggleSoft Contributor License Agreement; see [CONTRIBUTING.md](CONTRIBUTING.md).

## License

TidyPaws is free software, released under the GNU General Public License v3.0 (see [LICENSE](LICENSE)). It includes
Homebrew's list of the files apps leave behind, under the BSD 2-Clause License, and Space Map's bubbles are laid out
the way d3-hierarchy lays them out, ported from it under the ISC License. What Privacy clears is translated from
BleachBit's cleaners, under the GNU General Public License. [LICENSING.md](LICENSING.md) has the details, and the app
carries it with the licenses, behind Show Licenses in About TidyPaws.
