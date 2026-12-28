#!/bin/bash
# Makes the two files for beta testers who don't build the apps: a disk image for the Mac and an APK for the
# phone. They land in build/beta. Usage: ./scripts/make_beta.sh
#
# The version is the one in the apps. For a new beta, first raise it in android/app/build.gradle.kts, in the Xcode
# project and in the changelog. scripts/tests/test_versions.py fails if one of them is left behind.
#
# Neither is signed for the public: the Mac app has no Apple certificate, and the APK has this computer's own
# test key. A real release needs both, see decision 071.
set -euo pipefail
cd "$(dirname "$0")/.."
version="$(sed -n 's/^ *versionName = "\(.*\)"$/\1/p' android/app/build.gradle.kts)"
if [ -z "$version" ] || ! grep -q "^## $version, " CHANGELOG.md; then
    echo "The version '$version' of the apps is not in the changelog."
    exit 1
fi
here="$PWD"
work="$here/build/beta-work"
out="$here/build/beta"
sdk="${ANDROID_HOME:-$HOME/Library/Android/sdk}"
export JAVA_HOME="${JAVA_HOME:-/Applications/Android Studio.app/Contents/jbr/Contents/Home}" ANDROID_HOME="$sdk"
mkdir -p "$work" "$out"

echo "Building the Mac app…"
# Without the maps, every folder of this computer would be readable in the app.
xcodebuild -quiet -project mac/Bringback.xcodeproj -scheme Bringback -configuration Release \
    -derivedDataPath "$work/mac" -destination 'platform=macOS,arch=arm64' \
    OTHER_CFLAGS="\$(inherited) -ffile-prefix-map=$here=." \
    OTHER_CPLUSPLUSFLAGS="\$(inherited) -ffile-prefix-map=$here=." \
    OTHER_SWIFT_FLAGS="\$(inherited) -file-prefix-map $here=." DEBUG_INFORMATION_FORMAT=dwarf build

echo "Building the phone app…"
# Without the accessibility service, because Google blocks a download that has one in some countries.
(cd android && ./gradlew --console=plain -q -PwithoutTouch :app:assembleRelease)

echo "Packing…"
disk="$(mktemp -d "$work/disk.XXXXXX")"
app="$disk/Bringback.app"
cp -R "$work/mac/Build/Products/Release/Bringback.app" "$app"
mac_version="$(plutil -extract CFBundleShortVersionString raw "$app/Contents/Info.plist")"
if [ "$mac_version" != "$version" ]; then
    echo "The Mac app says $mac_version, but the phone app says $version."
    exit 1
fi
# The list for debugging names every folder as well.
strip -S -x "$app/Contents/MacOS/Bringback" 2>/dev/null
# From the inside out, and without a name. The hardened runtime would refuse our own library without a certificate.
find "$app/Contents/Frameworks" -name '*.dylib' -exec codesign --force --sign - {} \;
codesign --force --sign - "$app/Contents/Resources/BringbackMicrophone.driver"
codesign --force --sign - "$app"
codesign --verify --deep --strict "$app"
# Older versions of macOS do not have what the app brings along. If it does not look for that in itself, it does not
# even open there, and a new Mac hides the mistake.
if otool -L "$app/Contents/MacOS/Bringback" | grep -q '@rpath/' &&
    ! otool -l "$app/Contents/MacOS/Bringback" | grep -A2 LC_RPATH | grep -q '@executable_path/../Frameworks'; then
    echo "The Mac app would not open on older versions of macOS."
    exit 1
fi
for library in $(otool -L "$app/Contents/MacOS/Bringback" | sed -n 's|^.*@rpath/\([^ ]*\) .*|\1|p'); do
    lipo "$app/Contents/Frameworks/$library" -verify_arch arm64
done
ln -s /Applications "$disk/Applications"
cp scripts/beta/first-start.txt "$disk/Read me first.txt"
{
    echo "Bringback is under the Apache License 2.0. It contains the following work of others."
    find "$work/mac/SourcePackages/checkouts" -maxdepth 2 \( -iname 'LICENSE*' -o -iname 'NOTICE*' \) -type f | sort |
        while read -r file; do
            printf '\n\n==== %s ====\n\n' "${file#"$work/mac/SourcePackages/checkouts/"}"
            cat "$file"
        done
} > "$disk/Licenses.txt"
image="$out/Bringback-$version.dmg"
hdiutil create -quiet -ov -volname "Bringback" -srcfolder "$disk" -format UDZO "$image"

apk="$out/Bringback-$version.apk"
tools="$(find "$sdk/build-tools" -mindepth 1 -maxdepth 1 | sort -V | tail -1)"
"$tools/zipalign" -f -p 4 android/app/build/outputs/apk/release/app-release-unsigned.apk "$work/aligned.apk"
# Signed the older way as well, because some apps that open such files know only that one.
"$tools/apksigner" sign --v4-signing-enabled false --v2-signing-enabled true --min-sdk-version 24 --ks "$HOME/.android/debug.keystore" --ks-pass pass:android --out "$apk" "$work/aligned.apk"
"$tools/apksigner" verify "$apk"
if "$tools/aapt2" dump xmltree --file AndroidManifest.xml "$apk" | grep -q BIND_ACCESSIBILITY_SERVICE; then
    echo "The phone app has an accessibility service, so phones in some countries would refuse it."
    exit 1
fi

echo "Looking for anything private…"
private=(-e "$HOME" -e "$(git config user.email)")
if grep -rlaF "${private[@]}" "$app" "$disk/Licenses.txt" || unzip -p "$apk" | grep -aqF "${private[@]}"; then
    echo "The apps name this computer or its owner. Don't share them."
    exit 1
fi
(cd "$out" && shasum -a 256 "$(basename "$image")" "$(basename "$apk")" | tee "SHA256-$version.txt")
echo "Ready in build/beta."
