#!/bin/sh
# Builds and runs the page timings' checks (Tests/PerformanceCheck.swift) against Facets/Performance.swift.
set -eu
cd "$(dirname "$0")/.."
TEMP="$(mktemp -d)"
trap 'rm -rf "$TEMP"' EXIT
swiftc -parse-as-library -o "$TEMP/performance-check" Facets/Performance.swift Tests/PerformanceCheck.swift
"$TEMP/performance-check"
