#!/bin/sh
# Builds and runs the network log's checks (Tests/NetworkCheck.swift) against Facets/Network.swift.
set -eu
cd "$(dirname "$0")/.."
TEMP="$(mktemp -d)"
trap 'rm -rf "$TEMP"' EXIT
swiftc -parse-as-library -o "$TEMP/network-check" Facets/Network.swift Tests/NetworkCheck.swift
"$TEMP/network-check"
