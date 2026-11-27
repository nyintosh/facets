#!/bin/sh
# Builds and runs the bento packer's checks (Tests/BentoCheck.swift) against Facets/Bento.swift.
set -eu
cd "$(dirname "$0")/.."
TEMP="$(mktemp -d)"
trap 'rm -rf "$TEMP"' EXIT
swiftc -parse-as-library -o "$TEMP/bento-check" Facets/Bento.swift Tests/BentoCheck.swift
"$TEMP/bento-check"
