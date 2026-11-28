#!/bin/sh
# Builds and runs the debugger's checks (Tests/DebuggerCheck.swift) against Facets/Debugger.swift.
set -eu
cd "$(dirname "$0")/.."
TEMP="$(mktemp -d)"
trap 'rm -rf "$TEMP"' EXIT
swiftc -parse-as-library -o "$TEMP/debugger-check" Facets/Debugger.swift Tests/DebuggerCheck.swift
"$TEMP/debugger-check"
