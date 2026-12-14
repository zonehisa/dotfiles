#!/bin/bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
SRC="$SCRIPT_DIR/AppleTranslateDaemon.swift"
OUT="${1:-$SCRIPT_DIR/apple-translate-daemon}"
TMP_OUT="${OUT}.tmp.$$"

trap 'rm -f "$TMP_OUT"' EXIT

if ! command -v swiftc >/dev/null 2>&1; then
  echo "Error: swiftc not found (install Xcode Command Line Tools)" >&2
  exit 1
fi

mkdir -p "$(dirname "$OUT")"
swiftc -O -parse-as-library "$SRC" -o "$TMP_OUT"
mv -f "$TMP_OUT" "$OUT"
chmod +x "$OUT"
echo "Built: $OUT"
