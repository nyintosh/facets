#!/bin/sh
# Builds and runs a route's checks (Tests/RouteCheck.swift) against Facets/Route.swift.
set -eu
cd "$(dirname "$0")/.."
TEMP="$(mktemp -d)"
trap 'rm -rf "$TEMP"' EXIT
swiftc -parse-as-library -o "$TEMP/route-check" Facets/Route.swift Tests/RouteCheck.swift
"$TEMP/route-check"
