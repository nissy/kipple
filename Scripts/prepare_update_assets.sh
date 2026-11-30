#!/bin/bash
set -euo pipefail

fail() {
    printf 'Error: %s\n' "$*" >&2
    exit 1
}

[ "$#" -eq 3 ] || [ "$#" -eq 4 ] || fail "Usage: $0 <notarized-dmg> <sparkle-bin-dir> <output-dir> [--replace-assets]"
dmg=$1
sparkle_bin=$2
output=$3
mode=${4:-}
[ -z "$mode" ] || [ "$mode" = --replace-assets ] || fail "Unknown option: $mode"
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
if [ "${mode}" != --replace-assets ]; then
    [ ! -e "$destination" ] || fail "Release assets already exist: $destination"
fi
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

python3 - "$assets" "$destination" "$mode" <<'PY'
import fcntl
import os
from pathlib import Path
import sys

source, destination = map(Path, sys.argv[1:3])
directory = os.open(destination.parent, os.O_RDONLY | os.O_DIRECTORY)
try:
    fcntl.flock(directory, fcntl.LOCK_EX)
    if destination.is_symlink() or (destination.exists() and not destination.is_dir()):
        sys.exit(f"Error: Expected a release directory: {destination}")
    if not destination.exists():
        source.rename(destination)
    elif sys.argv[3] == "--replace-assets":
        dmg = destination / "Kipple.dmg"
        appcast = destination / "appcast.xml"
        if dmg.is_dir() or appcast.is_dir():
            sys.exit(f"Error: An asset path is a directory: {destination}")
        # Install the verified feed last so a partial replacement cannot leave a stale feed.
        appcast.unlink(missing_ok=True)
        (source / dmg.name).replace(dmg)
        (source / appcast.name).replace(appcast)
    else:
        sys.exit(f"Error: Release assets already exist: {destination}")
finally:
    os.close(directory)
PY
printf 'Attach %s/Kipple.dmg and %s/appcast.xml to release %s.\n' "$destination" "$destination" "$tag"
