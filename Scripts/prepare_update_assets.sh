#!/bin/bash
set -euo pipefail

fail() {
    printf 'Error: %s\n' "$*" >&2
    exit 1
}

[ "$#" -eq 3 ] || fail "Usage: $0 <notarized-dmg> <sparkle-bin-dir> <output-dir>"
dmg=$1
sparkle_bin=$2
output=$3
account=com.nissy.Kipple
repo=https://github.com/nissy/kipple

[ -f "$dmg" ] || fail "Build and notarize the DMG first: $dmg"
[ -x "$sparkle_bin/generate_appcast" ] || fail "Build the Developer ID archive to resolve Sparkle's tools"

mkdir -p "$output"
work=$(mktemp -d "$output/.update.XXXXXX")
mount="$work/mount"
assets="$work/assets"
mounted=false
cleanup() {
    if $mounted; then
        hdiutil detach "$mount" >/dev/null || return
    fi
    rm -rf "$work"
}
trap cleanup EXIT
mkdir "$mount" "$assets"
asset="$assets/Kipple.dmg"
cp "$dmg" "$asset"
xcrun stapler validate "$asset"
codesign --verify --strict "$asset"
hdiutil attach -readonly -nobrowse -mountpoint "$mount" "$asset" >/dev/null
mounted=true

app="$mount/Kipple.app"
plist="$app/Contents/Info.plist"
codesign --verify --deep --strict "$app"
plist_value() {
    /usr/bin/plutil -extract "$1" raw -o - "$plist"
}

[ "$(plist_value CFBundleIdentifier)" = "$account" ] || fail "Unexpected app bundle identifier"
version=$(plist_value CFBundleShortVersionString)
[[ "$version" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]] || fail "Invalid release version: $version"
[ "$(plist_value SUFeedURL)" = "$repo/releases/latest/download/appcast.xml" ] || fail "Unexpected appcast URL"
[ "$(plist_value SURequireSignedFeed)" = true ] || fail "The app must require a signed feed"
public_key=$(plist_value SUPublicEDKey)
hdiutil detach "$mount" >/dev/null
mounted=false

tag="v$version"
destination="$output/$tag"
[ ! -e "$destination" ] || fail "Release assets already exist: $destination"
[ "$("$sparkle_bin/generate_keys" --account "$account" -p)" = "$public_key" ] \
    || fail "The Keychain signing key does not match the public key embedded in the app"

"$sparkle_bin/generate_appcast" --account "$account" \
    --download-url-prefix "$repo/releases/download/$tag/" \
    --link "$repo/releases/tag/$tag" --full-release-notes-url "$repo/releases" "$assets"
appcast="$assets/appcast.xml"
signature=$(/usr/bin/xmllint --xpath 'string(//enclosure/@*[local-name()="edSignature"])' "$appcast")
[ -n "$signature" ] || fail "Appcast does not contain a DMG signature"
"$sparkle_bin/sign_update" --account "$account" --verify "$asset" "$signature"
"$sparkle_bin/sign_update" --account "$account" --verify "$appcast"

python3 -c 'import os, sys; os.rename(sys.argv[1], sys.argv[2])' "$assets" "$destination"
printf 'Attach %s/Kipple.dmg and %s/appcast.xml to release %s.\n' "$destination" "$destination" "$tag"
