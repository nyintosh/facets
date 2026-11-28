#!/bin/sh
# Builds and runs the page timelines' checks (Tests/PageTimelineCheck.swift) against Facets/PageTimeline.swift.
set -eu
cd "$(dirname "$0")/.."
TEMP="$(mktemp -d)"
trap 'rm -rf "$TEMP"' EXIT
swiftc -parse-as-library -o "$TEMP/timeline-check" Facets/PageTimeline.swift Tests/PageTimelineCheck.swift
"$TEMP/timeline-check"
