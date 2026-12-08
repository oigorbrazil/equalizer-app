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
ln -s /Applications "$contents/Applications"
hdiutil create -volname "System Sound" -srcfolder "$contents" -fs HFS+ -format UDZO "$image"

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
