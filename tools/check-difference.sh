#!/bin/sh
# Builds and runs the picture comparison's checks (Tests/ImageDifferenceCheck.swift) against Facets/ImageDifference.swift.
set -eu
cd "$(dirname "$0")/.."
TEMP="$(mktemp -d)"
trap 'rm -rf "$TEMP"' EXIT
swiftc -O -parse-as-library -o "$TEMP/difference-check" Facets/ImageDifference.swift Tests/ImageDifferenceCheck.swift
"$TEMP/difference-check"
