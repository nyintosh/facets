#!/bin/sh
# Builds and runs the audit results' checks (Tests/AuditCheck.swift) against Facets/Audit.swift.
set -eu
cd "$(dirname "$0")/.."
TEMP="$(mktemp -d)"
trap 'rm -rf "$TEMP"' EXIT
swiftc -parse-as-library -o "$TEMP/audit-check" Facets/Audit.swift Tests/AuditCheck.swift
"$TEMP/audit-check"
