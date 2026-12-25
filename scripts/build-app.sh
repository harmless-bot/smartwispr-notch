#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT_DIR"

config="${1:-release}"
case "$config" in
    debug|release) ;;
    *)
        echo "Usage: $0 [debug|release]" >&2
        exit 1
        ;;
esac

echo "Building SmartWispr ($config)..." >&2
swift build -c "$config" --product SmartWispr >&2

bin_path="$(swift build -c "$config" --show-bin-path)"
binary="$bin_path/SmartWispr"
if [[ ! -x "$binary" ]]; then
    echo "Error: built binary not found at $binary" >&2
    exit 1
fi

app="$ROOT_DIR/.build/$config/SmartWispr.app"
rm -rf "$app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"

cp "$binary" "$app/Contents/MacOS/SmartWispr"
chmod +x "$app/Contents/MacOS/SmartWispr"
cp "$ROOT_DIR/Resources/Info.plist" "$app/Contents/Info.plist"

for bundle in "$bin_path"/*.bundle; do
    [[ -d "$bundle" ]] || continue
    cp -R "$bundle" "$app/Contents/Resources/"
done

icns="$ROOT_DIR/.build/AppIcon.icns"
icon_script="$ROOT_DIR/scripts/generate-icon.swift"
if [[ ! -f "$icns" || "$icon_script" -nt "$icns" ]]; then
    echo "Generating AppIcon.icns..." >&2
    tmp_dir="$(mktemp -d)"
    trap 'rm -rf "$tmp_dir"' EXIT
    tmp_iconset="$tmp_dir/AppIcon.iconset"
    swift "$icon_script" "$tmp_iconset" >&2
    iconutil -c icns "$tmp_iconset" -o "$icns" >&2
    rm -rf "$tmp_dir"
    trap - EXIT
fi
cp "$icns" "$app/Contents/Resources/AppIcon.icns"

if [[ -n "${CODESIGN_IDENTITY:-}" ]]; then
    identity="$CODESIGN_IDENTITY"
else
    detected="$(security find-identity -v -p codesigning 2>/dev/null | awk '/^[[:space:]]*[0-9]+\)/ { print $2; exit }' || true)"
    if [[ -n "$detected" ]]; then
        identity="$detected"
    else
        identity="-"
    fi
fi

echo "Signing $app with identity: $identity" >&2
codesign \
    --force \
    --deep \
    --sign "$identity" \
    --entitlements "$ROOT_DIR/Resources/SmartWispr.entitlements" \
    "$app" >&2

codesign --verify --deep --strict "$app" >&2

echo "$app"
