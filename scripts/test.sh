#!/bin/bash
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
OUT="$(mktemp -d)"
swiftc "$ROOT/Sources/Layout.swift" "$ROOT/Tests/main.swift" -o "$OUT/tests"
"$OUT/tests"
