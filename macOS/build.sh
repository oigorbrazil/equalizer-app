#!/usr/bin/env bash
set -euo pipefail

if [[ "$(uname -s)" != Darwin ]]; then
    printf '%s\n' 'A compilação do Equalizer Opus para macOS requer um Mac com as ferramentas do Xcode.' >&2
    exit 1
fi

here="$(cd "$(dirname "$0")" && pwd)"
output="${1:-$here/build}"
mkdir -p "$output"
output="$(cd "$output" && pwd)"
sdk="$(xcrun --sdk macosx --show-sdk-path)"
stage="$(mktemp -d "$output/.opus.XXXXXX")"
trap 'rm -rf "$stage"' EXIT

app="$stage/Equalizer Opus.app"
binary="$app/Contents/MacOS/EqualizerOpus"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"

xcrun --sdk macosx clang++ -std=c++20 -O2 -fobjc-arc -Wall -Wextra \
    -arch arm64 -arch x86_64 -isysroot "$sdk" -mmacosx-version-min=15.0 \
    "$here/EqualizerOpus.mm" "$here/SystemAudio.mm" "$here/EqualizerCore.cpp" \
    "$here/../filters/BiQuad.cpp" -framework AppKit -framework Foundation \
    -framework AudioToolbox -framework CoreAudio -framework UniformTypeIdentifiers \
    -o "$binary"

cp "$here/Info.plist" "$app/Contents/Info.plist"
cp "$here/../License.txt" "$app/Contents/Resources/"
for name in 'Bass Boost' Classic Dance Rock Vocal; do
    cp "$here/../PeaceFrontend/Peace/Configurations/$name.peace" "$app/Contents/Resources/"
done

plutil -lint "$app/Contents/Info.plist"
xcrun lipo -verify_arch arm64 x86_64 "$binary"
dest="$output/Equalizer Opus.app"
ditto "$app" "$dest"
codesign --force --sign "${OPUS_SIGN_IDENTITY:--}" "$dest"
codesign --verify --strict "$dest"
printf '%s\n' "$dest"
