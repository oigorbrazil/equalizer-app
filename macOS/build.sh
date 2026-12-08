#!/usr/bin/env bash
set -euo pipefail

if [[ "$(uname -s)" != Darwin ]]; then
    printf '%s\n' 'A compilação do System Sound para macOS requer um Mac com as ferramentas do Xcode.' >&2
    exit 1
fi

here="$(cd "$(dirname "$0")" && pwd)"
output="${1:-$here/build}"
mkdir -p "$output"
output="$(cd "$output" && pwd)"
sdk="$(xcrun --sdk macosx --show-sdk-path)"
stage="$(mktemp -d "$output/.opus.XXXXXX")"
trap 'rm -rf "$stage"' EXIT

app="$stage/System Sound.app"
binary="$app/Contents/MacOS/SystemSound"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"

xcrun --sdk macosx clang++ -std=c++20 -O2 -fobjc-arc -Wall -Wextra \
    -arch arm64 -arch x86_64 -isysroot "$sdk" -mmacosx-version-min=15.0 \
    "$here/SystemSound.mm" "$here/MainView.mm" "$here/SettingsView.mm" "$here/Style.mm" \
    "$here/SystemAudio.mm" "$here/EqualizerCore.cpp" \
    "$here/../OpusEngine/OpusDsp.cpp" -framework AppKit -framework Foundation \
    -framework AudioToolbox -framework CoreAudio -framework UniformTypeIdentifiers \
    -framework ServiceManagement \
    -o "$binary"

# app icon: drawn by MakeIcon, packed by iconutil
xcrun --sdk macosx clang++ -std=c++20 -O2 -fobjc-arc -Wall -Wextra -isysroot "$sdk" -mmacosx-version-min=15.0     "$here/MakeIcon.mm" -framework AppKit -o "$stage/MakeIcon"
"$stage/MakeIcon" "$stage/AppIcon.iconset"
iconutil -c icns "$stage/AppIcon.iconset" -o "$app/Contents/Resources/AppIcon.icns"

cp "$here/Info.plist" "$app/Contents/Info.plist"
cp "$here/../License.txt" "$app/Contents/Resources/"
for name in 'Bass Boost' Classic Dance Rock Vocal; do
    cp "$here/../Presets/$name.peace" "$app/Contents/Resources/"
done

plutil -lint "$app/Contents/Info.plist"
xcrun lipo "$binary" -verify_arch arm64 x86_64
dest="$output/System Sound.app"
ditto "$app" "$dest"
sign_identity="${OPUS_SIGN_IDENTITY:--}"
if [[ "$sign_identity" == - ]]; then
    codesign --force --sign - "$dest"
else
    plutil -lint "$here/SystemSound.entitlements"
    codesign --force --sign "$sign_identity" --options runtime --timestamp --entitlements "$here/SystemSound.entitlements" "$dest"
fi
codesign --verify --strict "$dest"
printf '%s\n' "$dest"
