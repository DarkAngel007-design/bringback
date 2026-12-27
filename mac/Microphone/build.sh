#!/bin/bash
# Builds the microphone driver as a bundle: build.sh <folder> [identity to sign with]
# With --check, it only tests the driver, and leaves nothing behind.
set -euo pipefail
here="$(cd "$(dirname "$0")" && pwd)"

compile() {
    xcrun clang -std=c17 -Wall -Wextra -Wno-unused-parameter -Werror -O2 -arch arm64 -mmacosx-version-min=14.5 \
        -framework CoreAudio -framework CoreFoundation "$@"
}

if [ "${1:-}" = "--check" ]; then
    folder="$(mktemp -d)"
    trap 'rm -r "$folder"' EXIT
    # Also finds what reads or writes where it should not.
    compile -g -fsanitize=address,undefined -bundle "$here/BringbackMicrophone.c" -o "$folder/driver"
    compile -g -fsanitize=address,undefined "$here/check.c" -o "$folder/check"
    "$folder/check" "$folder/driver"
    exit
fi

bundle="$1/BringbackMicrophone.driver"
mkdir -p "$bundle/Contents/MacOS"
compile -fvisibility=hidden -bundle "$here/BringbackMicrophone.c" -o "$bundle/Contents/MacOS/BringbackMicrophone"
cp "$here/Info.plist" "$bundle/Contents/Info.plist"
codesign --force --sign "${2:--}" "$bundle" 2>/dev/null
