#!/bin/bash
# Builds the Mac app and opens it. Nothing goes over the internet, except the first download of the
# Swift packages.
#
# It quits a running copy first and removes other copies in the build folder. Two copies once made
# the older one open, which the firewall blocks and which cannot talk to a newer phone app.
set -euo pipefail
cd "$(dirname "$0")/.."

app="mac/build/Build/Products/Debug/Bringback.app"
id="io.github.darkangel007-design.bringback"

echo "Building Bringback…"
xcodebuild -quiet -project mac/Bringback.xcodeproj -scheme Bringback -configuration Debug \
    -derivedDataPath mac/build build

if pgrep -xq Bringback; then
    echo "Closing the copy that is open…"
    osascript -e "tell application id \"$id\" to quit" >/dev/null 2>&1 || true
    for _ in {1..20}; do pgrep -xq Bringback || break; sleep 0.25; done
    if pgrep -xq Bringback; then
        echo "Bringback is still open. Quit it from its menu, then run this again."
        exit 1
    fi
fi

# macOS ties its permissions to the signature. Without a certificate every build looks like a new app,
# and macOS asks again each time. Xcode makes one for free, for anyone who is signed in there.
certificate=$(security find-identity -v -p codesigning | awk -F'"' '/Apple Development/ {print $2; exit}')
if [ -n "$certificate" ]; then
    codesign --force --sign "$certificate" "$app/Contents/Resources/BringbackMicrophone.driver"
    codesign --force --sign "$certificate" "$app"
fi

# Only what this repository's own builds have left behind.
rm -rf mac/build/Build/Products/Release/Bringback.app mac/build/xcode

open "$app"
echo "Bringback is open. Look for the boomerang in the menu bar."
