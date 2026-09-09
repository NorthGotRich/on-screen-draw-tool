#!/bin/zsh
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "$0")" && pwd)"
cd "$ROOT_DIR"
mkdir -p "$ROOT_DIR/Resources"

# Full-bleed 1024 square. macOS applies the Dock squircle.
# Do not pre-round, and never set NSApp.applicationIconImage.
swift "$ROOT_DIR/scripts/render-icon.swift" "$ROOT_DIR/Resources/icon-1024.png"
build_iconset() {
  local src="$1"
  local iconset="$2"
  if [[ ! -f "$src" ]]; then
    echo "Missing $src" >&2
    exit 1
  fi
  rm -rf "$iconset"
  mkdir -p "$iconset"
  render_size() {
    local pixels="$1"
    local name="$2"
    sips -z "$pixels" "$pixels" "$src" --out "$iconset/${name}.png" >/dev/null
  }
  render_size 16 icon_16x16
  render_size 32 icon_16x16@2x
  render_size 32 icon_32x32
  render_size 64 icon_32x32@2x
  render_size 128 icon_128x128
  render_size 256 icon_128x128@2x
  render_size 256 icon_256x256
  render_size 512 icon_256x256@2x
  render_size 512 icon_512x512
  render_size 1024 icon_512x512@2x
}

ICONSET="$ROOT_DIR/Resources/AppIcon.iconset"
build_iconset "$ROOT_DIR/Resources/icon-1024.png" "$ICONSET"
iconutil -c icns "$ICONSET" -o "$ROOT_DIR/Resources/AppIcon.icns"
cp "$ROOT_DIR/Resources/AppIcon.icns" "$ROOT_DIR/Resources/ScreenDraw.icns"

swift build -c release --product ScreenDraw
BIN_DIR="$(swift build -c release --show-bin-path)"
APP_DIR="$ROOT_DIR/ScreenDraw.app"

rm -rf "$APP_DIR"
mkdir -p "$APP_DIR/Contents/MacOS" "$APP_DIR/Contents/Resources"
cp "$BIN_DIR/ScreenDraw" "$APP_DIR/Contents/MacOS/ScreenDraw"
cp "$ROOT_DIR/Resources/AppIcon.icns" "$APP_DIR/Contents/Resources/AppIcon.icns"
cp "$ROOT_DIR/Resources/AppIcon.icns" "$APP_DIR/Contents/Resources/ScreenDraw.icns"
cp "$ROOT_DIR/Resources/Info.plist" "$APP_DIR/Contents/Info.plist"
cp "$ROOT_DIR/Resources/MenuBarPencil.png" "$APP_DIR/Contents/Resources/MenuBarPencil.png"
cp "$ROOT_DIR/Resources/ToolbarPencil.png" "$APP_DIR/Contents/Resources/ToolbarPencil.png"
cp "$ROOT_DIR/Resources/Wordmark.png" "$APP_DIR/Contents/Resources/Wordmark.png"

echo "Built $APP_DIR"
