#!/bin/sh
# Builds and runs the Elements tab's checks (Tests/DOMTreeCheck.swift) against Facets/DOMTree.swift and Facets/Styles.swift.
set -eu
cd "$(dirname "$0")/.."
TEMP="$(mktemp -d)"
trap 'rm -rf "$TEMP"' EXIT
swiftc -parse-as-library -o "$TEMP/dom-check" Facets/DOMTree.swift Facets/Styles.swift Tests/DOMTreeCheck.swift
"$TEMP/dom-check"
