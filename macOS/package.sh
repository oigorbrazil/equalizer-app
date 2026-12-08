#!/usr/bin/env bash
set -euo pipefail

if [[ "$(uname -s)" != Darwin ]]; then
    printf '%s\n' 'A criação do instalador requer macOS e as ferramentas do Xcode.' >&2
    exit 1
fi

here="$(cd "$(dirname "$0")" && pwd)"
output="${1:-$here/build}"
sign_identity="${OPUS_SIGN_IDENTITY:--}"
notary_profile="${OPUS_NOTARY_PROFILE:-}"
if [[ -n "$notary_profile" && "$sign_identity" == - ]]; then
    printf '%s\n' 'Para notarizar o instalador, informe um certificado Developer ID Application.' >&2
    exit 1
fi

mkdir -p "$output"
output="$(cd "$output" && pwd)"
stage="$(mktemp -d "${TMPDIR:-/tmp}/system-sound-package.XXXXXX")"
trap 'rm -rf "$stage"' EXIT

image="$stage/SystemSound-macOS-universal.dmg"
contents="$stage/image"
mkdir -p "$contents"
bash "$here/build.sh" "$contents"
app="$contents/System Sound.app"

# Installer window: background drawn by MakeBackground, layout written by dmgbuild
# (dmg-settings.py). Without dmgbuild (offline) the .dmg is plain but still works.
sdk="$(xcrun --sdk macosx --show-sdk-path)"
xcrun --sdk macosx clang++ -std=c++20 -O2 -fobjc-arc -Wall -Wextra -isysroot "$sdk" -mmacosx-version-min=15.0 \
    "$here/MakeBackground.mm" -framework AppKit -o "$stage/MakeBackground"
"$stage/MakeBackground" "$stage/background"
tiffutil -cathidpicheck "$stage/background/background.png" "$stage/background/background@2x.png" -out "$stage/background.tiff"
if python3 -m venv "$stage/venv" && "$stage/venv/bin/pip" install --quiet --disable-pip-version-check 'dmgbuild>=1.6,<2'; then
    "$stage/venv/bin/dmgbuild" -s "$here/dmg-settings.py" -D app="$app" -D background="$stage/background.tiff" \
        -D icon="$app/Contents/Resources/AppIcon.icns" "System Sound" "$image"
else
    printf '%s\n' 'dmgbuild indisponível: o .dmg sai sem o layout da janela.' >&2
    ln -s /Applications "$contents/Applications"
    hdiutil create -volname "System Sound" -srcfolder "$contents" -fs HFS+ -format UDZO "$image"
fi

if [[ "$sign_identity" != - ]]; then
    codesign --sign "$sign_identity" --timestamp "$image"
    codesign --verify --strict "$image"
fi
if [[ -n "$notary_profile" ]]; then
    notary_keychain=()
    if [[ -n "${OPUS_NOTARY_KEYCHAIN:-}" ]]; then
        notary_keychain=(--keychain "$OPUS_NOTARY_KEYCHAIN")
    fi
    xcrun notarytool submit "$image" --keychain-profile "$notary_profile" ${notary_keychain[@]+"${notary_keychain[@]}"} --wait
    xcrun stapler staple "$image"
    xcrun stapler validate "$image"
fi

hdiutil verify "$image"
destination="$output/SystemSound-macOS-universal.dmg"
mv -f "$image" "$destination"
printf '%s\n' "$destination"
