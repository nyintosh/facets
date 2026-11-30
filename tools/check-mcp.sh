#!/bin/sh
# Builds and runs the MCP protocol's checks (Tests/MCPCheck.swift) against Facets/MCPServer.swift.
set -eu
cd "$(dirname "$0")/.."
TEMP="$(mktemp -d)"
trap 'rm -rf "$TEMP"' EXIT
swiftc -parse-as-library -default-isolation MainActor -o "$TEMP/mcp-check" Facets/MCPServer.swift Tests/MCPCheck.swift
"$TEMP/mcp-check"
