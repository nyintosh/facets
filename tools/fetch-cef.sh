#!/bin/sh
# Downloads the Chromium Embedded Framework build Facets is made with into Vendor/CEF, checking it against CEF's
# published SHA-1. Run it once before the first build, and again after the version below changes.
set -eu

VERSION="158.0.6+g23f1736+chromium-158.0.8127.89"
SHA1="63faae7ccd6a497430c06d26b17c4cac20dca387"

cd "$(dirname "$0")/.."
NAME="cef_binary_${VERSION}_macosarm64_minimal"
URL="https://cef-builds.spotifycdn.com/$(printf '%s' "$NAME" | sed 's/+/%2B/g').tar.bz2"
TEMP="$(mktemp -d)"
trap 'rm -rf "$TEMP"' EXIT

curl -fL --progress-bar -o "$TEMP/cef.tar.bz2" "$URL"
echo "$SHA1  $TEMP/cef.tar.bz2" | shasum -a 1 -c -
tar -xjf "$TEMP/cef.tar.bz2" -C "$TEMP"
rm -rf Vendor/CEF
mkdir -p Vendor
mv "$TEMP/$NAME" Vendor/CEF
echo "CEF $VERSION is in Vendor/CEF."
