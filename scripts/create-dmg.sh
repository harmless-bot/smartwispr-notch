#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
app_path="${1:-$ROOT_DIR/.build/release/SmartWispr.app}"
out_dmg="${2:-$ROOT_DIR/dist/SmartWispr-1.0.0.dmg}"

if [[ ! -d "$app_path" ]]; then
    echo "Error: app bundle not found at $app_path" >&2
    exit 1
fi

mkdir -p "$(dirname "$out_dmg")"

stage="$(mktemp -d)"
trap 'rm -rf "$stage"' EXIT

ditto "$app_path" "$stage/SmartWispr.app"
ln -s /Applications "$stage/Applications"

hdiutil create \
    -volname "SmartWispr" \
    -srcfolder "$stage" \
    -ov \
    -format UDZO \
    "$out_dmg"

echo "Created $out_dmg"
