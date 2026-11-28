#!/bin/sh
# Builds and runs the Application tab's checks (Tests/ApplicationCheck.swift) against Facets/Application.swift.
set -eu
cd "$(dirname "$0")/.."
TEMP="$(mktemp -d)"
trap 'rm -rf "$TEMP"' EXIT
swiftc -parse-as-library -o "$TEMP/application-check" Facets/Application.swift Tests/ApplicationCheck.swift
"$TEMP/application-check"
