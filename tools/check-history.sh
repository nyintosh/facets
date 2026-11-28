#!/bin/sh
# Builds and runs the history's checks (Tests/HistoryCheck.swift) against Facets/History.swift.
set -eu
cd "$(dirname "$0")/.."
TEMP="$(mktemp -d)"
trap 'rm -rf "$TEMP"' EXIT
swiftc -parse-as-library -o "$TEMP/history-check" Facets/History.swift Tests/HistoryCheck.swift
"$TEMP/history-check"
