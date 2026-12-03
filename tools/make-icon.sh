#!/bin/bash
# Regenerates Resources/AppIcon.icns from tools/make-icon.swift (needs macOS: AppKit and iconutil).
set -euo pipefail
ROOT=$(cd "$(dirname "$0")/.." && pwd)
WORK=$(mktemp -d "${TMPDIR:-/tmp}/inboxbadge-icon.XXXXXX")
trap 'rm -rf "$WORK"' EXIT
swift "$ROOT/tools/make-icon.swift" "$WORK/AppIcon.iconset"
iconutil -c icns "$WORK/AppIcon.iconset" -o "$ROOT/Resources/AppIcon.icns"
cp "$WORK/AppIcon.iconset/icon_512x512@2x.png" "${1:-/dev/null}" 2>/dev/null || true
echo "wrote $ROOT/Resources/AppIcon.icns"
