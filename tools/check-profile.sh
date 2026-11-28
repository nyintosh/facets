#!/bin/sh
# Builds and runs the script profiles' checks (Tests/CPUProfileCheck.swift) against Facets/CPUProfile.swift.
set -eu
cd "$(dirname "$0")/.."
TEMP="$(mktemp -d)"
trap 'rm -rf "$TEMP"' EXIT
swiftc -parse-as-library -o "$TEMP/profile-check" Facets/CPUProfile.swift Tests/CPUProfileCheck.swift
"$TEMP/profile-check"
