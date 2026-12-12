# Licensing

TidyPaws is free software, released under the GNU General Public License version 3 ([LICENSE](LICENSE)).

## Other people's work

| What | Where | License |
|---|---|---|
| Homebrew's cask catalog: the files each cask's `zap` and `uninstall` stanzas name, which the uninstaller looks for alongside its own search | `Packages/TidyPawsKit/Sources/TidyPawsKit/Resources/Casks/casks.json`, made by `Tools/make-cask-rules.swift` | BSD 2-Clause ([LICENSES/Homebrew.txt](LICENSES/Homebrew.txt)) |
| d3-hierarchy's circle packing (`pack`, `packSiblings` and `packEnclose`), by Mike Bostock (https://github.com/d3/d3-hierarchy): how Space Map lays out its bubbles, ported to Swift | `Packages/TidyPawsKit/Sources/TidyPawsKit/SpaceMap/CirclePacking.swift` | ISC ([LICENSES/d3-hierarchy.txt](LICENSES/d3-hierarchy.txt)) |
| BleachBit's CleanerML cleaners for Chromium, Firefox, Safari and macOS, by Andrew Ziem and BleachBit's contributors (https://www.bleachbit.org): which files, folders and database entries Privacy clears, translated to Swift | `Packages/TidyPawsKit/Sources/TidyPawsKit/Privacy/` | GNU General Public License, version 3 or later ([LICENSE](LICENSE)) |

Only the paths and launch job labels are taken from the catalog, never anything it runs as a script. The list is made
again before a release from `https://formulae.brew.sh/api/cask.json`; TidyPaws never downloads it to uninstall an app.

TidyPaws carries this file, its license and the licenses above in `TidyPaws.app/Contents/Resources/Licenses`, and its
About window points to them.

Some ideas come from other open-source cleaners without any of their code: keeping one copy of duplicates by ordered
rules, as dupeGuru does, and comparing the first and last few kilobytes of files before hashing them whole, as czkawka
does.

BleachBit's options that can lose what people keep are left out of Privacy: sync data, passwords, form history,
search engines, and deleting whole Sessions, IndexedDB or Local Storage folders, where extensions keep their data too.
