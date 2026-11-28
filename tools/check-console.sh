#!/bin/sh
# Builds and runs the console's checks (Tests/ConsoleCheck.swift) against Facets/Console.swift.
set -eu
cd "$(dirname "$0")/.."
TEMP="$(mktemp -d)"
trap 'rm -rf "$TEMP"' EXIT
swiftc -parse-as-library -o "$TEMP/console-check" Facets/Console.swift Tests/ConsoleCheck.swift
"$TEMP/console-check"
