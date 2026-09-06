#!/bin/zsh
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "$0")" && pwd)"
cd "$ROOT_DIR"
mkdir -p "$ROOT_DIR/Resources"

ICON_SOURCE="$ROOT_DIR/Resources/ScreenDrawLogo.png"
if [[ ! -f "$ICON_SOURCE" ]]; then
  echo "Missing $ICON_SOURCE" >&2
  exit 1
fi
# The source may be a JPEG saved as .png; enlarge the pencil onto a full-bleed cream field.
swift "$ROOT_DIR/scripts/prepare-icon.swift" "$ICON_SOURCE" "$ROOT_DIR/Resources/icon-1024.png"

ICONSET="$ROOT_DIR/Resources/AppIcon.iconset"
rm -rf "$ICONSET"
mkdir -p "$ICONSET"

render_size() {
  local pixels="$1"
  local name="$2"
  sips -z "$pixels" "$pixels" "$ROOT_DIR/Resources/icon-1024.png" --out "$ICONSET/${name}.png" >/dev/null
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

iconutil -c icns "$ICONSET" -o "$ROOT_DIR/Resources/AppIcon.icns"

swift build -c release --product ScreenDraw
BIN_DIR="$(swift build -c release --show-bin-path)"
APP_DIR="$ROOT_DIR/ScreenDraw.app"

rm -rf "$APP_DIR"
mkdir -p "$APP_DIR/Contents/MacOS" "$APP_DIR/Contents/Resources"
cp "$BIN_DIR/ScreenDraw" "$APP_DIR/Contents/MacOS/ScreenDraw"
cp "$ROOT_DIR/Resources/AppIcon.icns" "$APP_DIR/Contents/Resources/AppIcon.icns"

cat > "$APP_DIR/Contents/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN"
  "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleDisplayName</key>
  <string>Screen Draw</string>
  <key>CFBundleExecutable</key>
  <string>ScreenDraw</string>
  <key>CFBundleIconFile</key>
  <string>AppIcon</string>
  <key>CFBundleIdentifier</key>
  <string>local.screendraw</string>
  <key>CFBundleName</key>
  <string>Screen Draw</string>
  <key>CFBundlePackageType</key>
  <string>APPL</string>
  <key>CFBundleShortVersionString</key>
  <string>1.0</string>
  <key>CFBundleVersion</key>
  <string>4</string>
  <key>LSApplicationCategoryType</key>
  <string>public.app-category.productivity</string>
  <key>NSHighResolutionCapable</key>
  <true/>
</dict>
</plist>
PLIST

echo "Built $APP_DIR"
