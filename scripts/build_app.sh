#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
TEMPLATE_DIR="$ROOT_DIR/app-template"
DIST_DIR="$ROOT_DIR/dist"
APP_DIR="$DIST_DIR/合盖继续工作.app"
CONTENTS_DIR="$APP_DIR/Contents"
MACOS_DIR="$CONTENTS_DIR/MacOS"
RESOURCES_DIR="$CONTENTS_DIR/Resources"
BUILD_DIR="$ROOT_DIR/build"

mkdir -p "$MACOS_DIR" "$RESOURCES_DIR" "$BUILD_DIR/ModuleCache"
cp "$TEMPLATE_DIR/AppSource/Info.plist" "$CONTENTS_DIR/Info.plist"

python3 "$TEMPLATE_DIR/AppSource/MakeIcon.py" "$RESOURCES_DIR/AppIcon.icns"

/usr/bin/swiftc \
  -parse-as-library \
  -module-cache-path "$BUILD_DIR/ModuleCache" \
  "$TEMPLATE_DIR/AppSource/KeepAwakeApp.swift" \
  -o "$MACOS_DIR/合盖继续工作"

chmod +x "$MACOS_DIR/合盖继续工作"
echo "$APP_DIR"
