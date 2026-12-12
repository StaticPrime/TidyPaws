#!/bin/bash
# Builds a debug copy of TidyPaws, puts it in /Applications and opens it, then shows TidyPaws' log messages until
# Control-C.
#
#   Tools/dev-install.sh            build, install, open, and show the logs
#   Tools/dev-install.sh --no-logs  the same, without the logs
#
# Debug builds must be signed by a team (see Config/Debug.xcconfig). Opening the app registers TidyPaws Helper as a login
# item; to take that back, run /Applications/TidyPaws.app/Contents/MacOS/TidyPaws -TPUnregister YES
set -euo pipefail

cd "$(dirname "$0")/.."
fail() { echo "dev-install: $*" >&2; exit 1; }
LOGS=true
for arg in "$@"; do
    case "$arg" in
        --no-logs) LOGS=false ;;
        *) fail "unknown argument \"$arg\". Use --no-logs, or nothing." ;;
    esac
done
grep -qs "^ *DEVELOPMENT_TEAM *= *[A-Z0-9]" Config/Signing.xcconfig \
    || fail "debug builds must be signed by a team: put DEVELOPMENT_TEAM in Config/Signing.xcconfig (see Config/Debug.xcconfig)"

mkdir -p build
echo "Building TidyPaws…"
if ! xcodebuild -project TidyPaws.xcodeproj -scheme TidyPaws -configuration Debug -derivedDataPath "$PWD/build/DerivedData" \
        -allowProvisioningUpdates build > build/dev-install.log 2>&1; then
    grep -E "error:" build/dev-install.log | sort -u || tail -40 build/dev-install.log
    fail "the build failed. The full log is in build/dev-install.log"
fi

# The copy that's open, and its Helper, make way for the new one.
pkill -x TidyPaws 2>/dev/null || true
echo "Copying it into /Applications…"
rm -rf /Applications/TidyPaws.app
ditto build/DerivedData/Build/Products/Debug/TidyPaws.app /Applications/TidyPaws.app
# A copy run from Xcode registers the Helper in its own build folder, and macOS keeps opening that one: take the
# registration back, so opening this copy registers its own.
/Applications/TidyPaws.app/Contents/MacOS/TidyPaws -TPUnregister YES > /dev/null 2>&1 || true
pkill -f "LoginItems/TidyPaws Helper.app/Contents/MacOS/TidyPaws Helper" 2>/dev/null || true
open /Applications/TidyPaws.app
if $LOGS; then
    echo "TidyPaws' log messages follow (Control-C stops them; TidyPaws keeps running)."
    exec /usr/bin/log stream --level info --style compact --predicate 'subsystem BEGINSWITH "com.pugglesoft.TidyPaws"'
fi
