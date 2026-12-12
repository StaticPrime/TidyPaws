#!/bin/bash
# Builds build/TidyPaws.pkg, an installer that puts TidyPaws.app in /Applications for all users, and beside it
# build/TidyPaws.dSYM.zip (debug symbols, for reading crash reports from that build).
#
#   Tools/make-installer.sh
#
# By default the app is ad-hoc signed and the installer is unsigned. That builds, but TidyPaws' programs only talk to
# each other when they're signed by their developer's team, so such a copy can't scan. To sign for distribution, set
# these first (the release workflow does this on GitHub):
#
#   DEVELOPER_ID_APPLICATION      the identity that signs the app, "Developer ID Application: Name (TEAMID)"
#   DEVELOPER_ID_INSTALLER        the identity that signs the installer, "Developer ID Installer: Name (TEAMID)"
#
# To also notarize the signed installer with Apple and staple the ticket to it, set either
#
#   NOTARY_PROFILE                a profile saved with `xcrun notarytool store-credentials`, or
#   NOTARY_KEY_PATH, NOTARY_KEY_ID, NOTARY_ISSUER_ID
#                                 an App Store Connect API key: the .p8 file, its key ID and its issuer ID
set -euo pipefail

cd "$(dirname "$0")/.."
WORK="$PWD/build/Installer"
OUTPUT="$PWD/build/TidyPaws.pkg"
SYMBOLS="$PWD/build/TidyPaws.dSYM.zip"
SCRIPTS="$PWD/Installer/scripts"
fail() { echo "make-installer: $*" >&2; exit 1; }

NOTARIZE=false
if [ -n "${NOTARY_PROFILE:-}" ] || [ -n "${NOTARY_KEY_PATH:-}" ]; then
    NOTARIZE=true
    [ -n "${DEVELOPER_ID_APPLICATION:-}" ] && [ -n "${DEVELOPER_ID_INSTALLER:-}" ] \
        || fail "notarizing needs both DEVELOPER_ID_APPLICATION and DEVELOPER_ID_INSTALLER"
    if [ -z "${NOTARY_PROFILE:-}" ]; then
        [ -f "$NOTARY_KEY_PATH" ] && [ -n "${NOTARY_KEY_ID:-}" ] && [ -n "${NOTARY_ISSUER_ID:-}" ] \
            || fail "an API key needs NOTARY_KEY_PATH (an existing .p8 file), NOTARY_KEY_ID and NOTARY_ISSUER_ID"
    fi
fi

rm -rf "$WORK" "$OUTPUT" "$SYMBOLS"
mkdir -p "$WORK/root" "$WORK/packages"

# 1. A Release archive of the app, for Macs with Apple silicon. The build log is only shown if it fails.
echo "Building TidyPaws.app…"
if ! xcodebuild -project TidyPaws.xcodeproj -scheme TidyPaws -configuration Release \
        -derivedDataPath "$WORK/DerivedData" -archivePath "$WORK/TidyPaws.xcarchive" \
        ARCHS=arm64 ONLY_ACTIVE_ARCH=NO archive > "$WORK/build.log" 2>&1; then
    grep -E "error:|\*\* ARCHIVE FAILED" "$WORK/build.log" || tail -40 "$WORK/build.log"
    echo "The build failed. The full log is in $WORK/build.log" >&2
    exit 1
fi
APP="$WORK/TidyPaws.xcarchive/Products/Applications/TidyPaws.app"
codesign --verify --strict --deep "$APP"

# What must be inside, and what each part may do.
HELPER="$APP/Contents/Library/LoginItems/TidyPaws Helper.app"
AGENT="$APP/Contents/Library/LaunchAgents/com.pugglesoft.TidyPaws.Helper.plist"
INSTALLER_SERVICE="$APP/Contents/XPCServices/UpdateInstaller.xpc"
IMAGING_SERVICE="$HELPER/Contents/XPCServices/Imaging.xpc"
TOOL="$APP/Contents/Helpers/tidypaws"
ADMIN_TOOL="$APP/Contents/Helpers/tidypaws-admin"
RULES="$HELPER/Contents/Resources/TidyPawsKit_TidyPawsKit.bundle/Contents/Resources/Rules"
for part in "$HELPER" "$INSTALLER_SERVICE" "$IMAGING_SERVICE"; do
    [ -d "$part" ] || fail "the app has no $(basename "$part") ($part)"
done
PROGRAM=$(/usr/libexec/PlistBuddy -c "Print :BundleProgram" "$AGENT" 2>/dev/null) || fail "the Helper's launch agent names no program"
[ -x "$APP/$PROGRAM" ] || fail "the Helper's launch agent starts $PROGRAM, which isn't in the app"
for service in com.pugglesoft.TidyPaws.Helper com.pugglesoft.TidyPaws.Helper.tool; do
    /usr/libexec/PlistBuddy -c "Print :MachServices:$service" "$AGENT" > /dev/null 2>&1 \
        || fail "the Helper's launch agent doesn't offer $service, so the window or the command couldn't reach it"
done
# The Helper lets the tidypaws command in by the identifier in its signature, which comes from the Info.plist built into
# it.
[ -x "$TOOL" ] || fail "the app has no tidypaws command ($TOOL)"
[ "$(codesign -dv "$TOOL" 2>&1 | sed -n 's/^Identifier=//p')" = com.pugglesoft.TidyPaws.cli ] \
    || fail "the tidypaws command isn't signed as com.pugglesoft.TidyPaws.cli, so the Helper wouldn't let it in"
# What needs an administrator's password is removed by the admin tool, and nothing else.
[ -x "$ADMIN_TOOL" ] || fail "the app has no admin tool ($ADMIN_TOOL)"
# Without its rules the Helper offers nothing and removes nothing.
ls "$RULES"/*.json > /dev/null 2>&1 || fail "the Helper has no cleaning rules ($RULES)"
for rules in "$RULES"/*.json; do
    plutil -convert json -o /dev/null "$rules" 2>/dev/null || fail "$(basename "$rules") isn't valid JSON"
done

entitled() { codesign -d --entitlements - --xml "$1" 2>/dev/null | grep -q "<key>$2</key>"; }
! entitled "$HELPER" com.apple.security.app-sandbox || fail "the Helper is sandboxed, so it couldn't clean the Mac"
! entitled "$INSTALLER_SERVICE" com.apple.security.app-sandbox || fail "the update installer is sandboxed, so it couldn't install updates"
entitled "$APP" com.apple.security.automation.apple-events || fail "TidyPaws can't ask to list and close browser tabs"
entitled "$HELPER" com.apple.security.automation.apple-events || fail "the Helper can't ask Finder to move an app to the Trash"
entitled "$IMAGING_SERVICE" com.apple.security.app-sandbox || fail "the Imaging service isn't sandboxed, so a damaged picture could reach the rest of the Mac"
[ "$(/usr/libexec/PlistBuddy -c "Print :XPCService:JoinExistingSession" "$INSTALLER_SERVICE/Contents/Info.plist" 2>/dev/null)" = "true" ] \
    || fail "the update installer doesn't join the app's session, so macOS couldn't ask for the password"
# The licenses of what TidyPaws includes from others, which have to go wherever it does.
for license in LICENSE LICENSING.md LICENSES/Homebrew.txt LICENSES/d3-hierarchy.txt; do
    [ -f "$APP/Contents/Resources/Licenses/$license" ] || fail "the app doesn't carry $license"
done
# What only debug builds have: the self-test.
if grep -aq "TPSelfTest" "$HELPER/Contents/MacOS/TidyPaws Helper"; then
    fail "the Helper was built with its debug code"
fi
[ -x "$SCRIPTS/postinstall" ] && sh -n "$SCRIPTS/postinstall" || fail "the installer's postinstall script is missing or doesn't parse"

DSYMS="$WORK/TidyPaws.xcarchive/dSYMs"
[ -d "$DSYMS/TidyPaws.app.dSYM" ] && [ -d "$DSYMS/TidyPaws Helper.app.dSYM" ] || fail "the archive lacks debug symbols"
ditto -c -k --norsrc --noqtn --keepParent "$DSYMS" "$SYMBOLS"

info() { /usr/libexec/PlistBuddy -c "Print :$1" "$APP/Contents/Info.plist" 2>/dev/null; }
IDENTIFIER=$(info CFBundleIdentifier)
VERSION=$(info CFBundleShortVersionString)
MIN_OS=$(info LSMinimumSystemVersion)
HOST_ARCHS=$(lipo -archs "$APP/Contents/MacOS/TidyPaws" | tr ' ' ',')

# 2. With a Developer ID, sign everything again for distribution: the hardened runtime, a secure timestamp, and the
#    entitlements the build gave each part, without the one that lets a debugger attach. Nested code is signed first, so
#    each signature seals the ones inside it.
sign() {
    local bundle=$1 entitlements="$WORK/$(basename "$1").entitlements"
    codesign -d --entitlements - --xml "$bundle" > "$entitlements" 2>/dev/null || true
    if [ -s "$entitlements" ]; then
        /usr/libexec/PlistBuddy -c "Delete :com.apple.security.get-task-allow" "$entitlements" > /dev/null 2>&1 || true
    fi
    if [ -s "$entitlements" ] && [ "$(plutil -convert json -o - "$entitlements" 2>/dev/null || echo "{}")" != "{}" ]; then
        codesign --force --options runtime --timestamp --entitlements "$entitlements" --sign "$DEVELOPER_ID_APPLICATION" "$bundle"
    else
        codesign --force --options runtime --timestamp --sign "$DEVELOPER_ID_APPLICATION" "$bundle"
    fi
}
if [ -n "${DEVELOPER_ID_APPLICATION:-}" ]; then
    # The build put its team in the code-signing requirements (TIDYPAWS_TEAM_ID): it must be the team that signs.
    TEAM=$(sed -nE 's/.*\(([A-Z0-9]{10})\)$/\1/p' <<< "$DEVELOPER_ID_APPLICATION")
    BUILT_FOR=$(/usr/libexec/PlistBuddy -c "Print :TidyTeamID" "$APP/Contents/Info.plist" 2>/dev/null)
    [ -z "$TEAM" ] || [ "$TEAM" = "$BUILT_FOR" ] \
        || fail "the app was built for team $BUILT_FOR: set TIDYPAWS_TEAM_ID to $TEAM (Config/Release.xcconfig)"
    echo "Signing TidyPaws with the Developer ID…"
    for part in "$IMAGING_SERVICE" "$HELPER" "$INSTALLER_SERVICE" "$TOOL" "$ADMIN_TOOL" "$APP"; do sign "$part"; done
    codesign --verify --strict --deep "$APP"
fi

# 3. The app package. Installers normally update any other copy of an app they find on the disk (in a build folder, say)
#    instead of installing it where they should, so relocation is turned off.
echo "Packaging…"
ditto "$APP" "$WORK/root/TidyPaws.app"
pkgbuild --quiet --analyze --root "$WORK/root" "$WORK/components.plist"
index=0
while plutil -extract "$index" xml1 -o /dev/null "$WORK/components.plist" 2>/dev/null; do
    plutil -replace "$index.BundleIsRelocatable" -bool NO "$WORK/components.plist"
    index=$((index + 1))
done
pkgbuild --quiet --root "$WORK/root" --component-plist "$WORK/components.plist" --install-location /Applications \
    --scripts "$SCRIPTS" --identifier "$IDENTIFIER" --version "$VERSION" "$WORK/packages/TidyPawsApp.pkg"

# 4. The installer: the startup disk only, macOS $MIN_OS or later, and Macs with Apple silicon only. Signed when there's
#    a Developer ID.
cat > "$WORK/Distribution.xml" <<XML
<?xml version="1.0" encoding="utf-8"?>
<installer-gui-script minSpecVersion="2">
    <title>TidyPaws</title>
    <options customize="never" require-scripts="false" hostArchitectures="$HOST_ARCHS"/>
    <domains enable_anywhere="false" enable_currentUserHome="false" enable_localSystem="true"/>
    <volume-check>
        <allowed-os-versions>
            <os-version min="$MIN_OS"/>
        </allowed-os-versions>
    </volume-check>
    <choices-outline>
        <line choice="default">
            <line choice="$IDENTIFIER"/>
        </line>
    </choices-outline>
    <choice id="default"/>
    <choice id="$IDENTIFIER" visible="false">
        <pkg-ref id="$IDENTIFIER"/>
    </choice>
    <pkg-ref id="$IDENTIFIER" version="$VERSION" onConclusion="none">#TidyPawsApp.pkg</pkg-ref>
</installer-gui-script>
XML
if [ -n "${DEVELOPER_ID_INSTALLER:-}" ]; then
    echo "Signing the installer with the Developer ID…"
    productbuild --quiet --distribution "$WORK/Distribution.xml" --package-path "$WORK/packages" \
        --sign "$DEVELOPER_ID_INSTALLER" --timestamp "$OUTPUT"
    pkgutil --check-signature "$OUTPUT" > /dev/null
else
    productbuild --quiet --distribution "$WORK/Distribution.xml" --package-path "$WORK/packages" "$OUTPUT"
fi

# 5. Notarization: Apple checks the installer and the app inside it, then the ticket is stapled to the installer so
#    Gatekeeper accepts it even offline.
notary() {
    if [ -n "${NOTARY_PROFILE:-}" ]; then
        xcrun notarytool "$@" --keychain-profile "$NOTARY_PROFILE"
    else
        xcrun notarytool "$@" --key "$NOTARY_KEY_PATH" --key-id "$NOTARY_KEY_ID" --issuer "$NOTARY_ISSUER_ID"
    fi
}
if $NOTARIZE; then
    echo "Notarizing with Apple (usually a few minutes)…"
    notary submit "$OUTPUT" --wait --timeout 1h --output-format json > "$WORK/notary.json" || true
    STATUS=$(plutil -extract status raw -o - "$WORK/notary.json" 2>/dev/null || echo "no answer")
    if [ "$STATUS" != Accepted ]; then
        SUBMISSION=$(plutil -extract id raw -o - "$WORK/notary.json" 2>/dev/null || true)
        [ -n "$SUBMISSION" ] && notary log "$SUBMISSION" "$WORK/notary-log.json" > /dev/null 2>&1 && cat "$WORK/notary-log.json"
        fail "notarization failed ($STATUS). Apple's answer is in $WORK/notary.json"
    fi
    xcrun stapler staple -q "$OUTPUT"
    xcrun stapler validate -q "$OUTPUT"
    spctl --assess --type install "$OUTPUT" 2>/dev/null || fail "Gatekeeper doesn't accept the notarized installer"
fi

if $NOTARIZE; then STATE="signed with the Developer ID and notarized"
elif [ -n "${DEVELOPER_ID_APPLICATION:-}" ]; then STATE="signed with the Developer ID, not notarized"
else STATE="ad-hoc signed, not notarized: it can't scan"
fi
echo "Built $OUTPUT (TidyPaws $VERSION, $IDENTIFIER, $HOST_ARCHS, $STATE)"
echo "Its debug symbols: $SYMBOLS"
