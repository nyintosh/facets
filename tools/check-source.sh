#!/bin/sh
# Builds and runs the script text's checks (Tests/SourceFormatCheck.swift) against Facets/SourceFormat.swift.
set -eu
cd "$(dirname "$0")/.."
TEMP="$(mktemp -d)"
trap 'rm -rf "$TEMP"' EXIT
swiftc -parse-as-library -o "$TEMP/source-check" Facets/SourceFormat.swift Tests/SourceFormatCheck.swift
"$TEMP/source-check"
