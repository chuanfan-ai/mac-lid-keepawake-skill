#!/usr/bin/env bash
set -euo pipefail

SKILL_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
WORKDIR="${1:-$PWD}"
TARGET_DIR="$WORKDIR/合盖继续工作工具"

mkdir -p "$TARGET_DIR"
cp -R "$SKILL_DIR/assets/app-template/." "$TARGET_DIR/"

mkdir -p "$TARGET_DIR/build/ModuleCache" "$TARGET_DIR/合盖继续工作.app/Contents/MacOS" "$TARGET_DIR/合盖继续工作.app/Contents/Resources"
cp "$TARGET_DIR/AppSource/Info.plist" "$TARGET_DIR/合盖继续工作.app/Contents/Info.plist"
python3 "$TARGET_DIR/AppSource/MakeIcon.py" "$TARGET_DIR/合盖继续工作.app/Contents/Resources/AppIcon.icns"

/usr/bin/swiftc \
  -parse-as-library \
  -module-cache-path "$TARGET_DIR/build/ModuleCache" \
  "$TARGET_DIR/AppSource/KeepAwakeApp.swift" \
  -o "$TARGET_DIR/合盖继续工作.app/Contents/MacOS/合盖继续工作"

chmod +x "$TARGET_DIR/合盖继续工作.app/Contents/MacOS/合盖继续工作"
echo "$TARGET_DIR/合盖继续工作.app"
