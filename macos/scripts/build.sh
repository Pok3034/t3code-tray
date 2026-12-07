#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
MACOS_DIR="$(cd "$SCRIPT_DIR/.." && pwd)"
DIST_DIR="$MACOS_DIR/dist"
APP_BUNDLE="$DIST_DIR/T3CodeTray.app"
CONTENTS_DIR="$APP_BUNDLE/Contents"
MACOS_BIN_DIR="$CONTENTS_DIR/MacOS"
RESOURCES_DIR="$CONTENTS_DIR/Resources"
OUT_BIN="$MACOS_BIN_DIR/T3CodeTray"

if [[ "$(uname -s)" != "Darwin" ]]; then
  echo "错误：macos/scripts/build.sh 需要在 macOS 上运行。" >&2
  exit 1
fi

if ! command -v swiftc >/dev/null 2>&1; then
  echo "错误：未找到 swiftc 编译器，请先运行：xcode-select --install" >&2
  exit 1
fi

rm -rf "$APP_BUNDLE"
mkdir -p "$MACOS_BIN_DIR" "$RESOURCES_DIR"

swiftc \
  -O \
  -framework AppKit \
  -framework Foundation \
  -o "$OUT_BIN" \
  "$MACOS_DIR/src/T3Inspector.swift" \
  "$MACOS_DIR/src/main.swift"

chmod +x "$OUT_BIN"

ICON_KEY_BLOCK=""
for candidate_app in \
  "/Applications/T3 Code (Beta).app" \
  "/Applications/T3 Code.app" \
  "$HOME/Applications/T3 Code (Beta).app" \
  "$HOME/Applications/T3 Code.app"; do
  if [[ -d "$candidate_app/Contents/Resources" ]]; then
    icns_file="$(find "$candidate_app/Contents/Resources" -maxdepth 1 -name '*.icns' | head -n 1 || true)"
    if [[ -n "$icns_file" && -f "$icns_file" ]]; then
      cp "$icns_file" "$RESOURCES_DIR/AppIcon.icns"
      ICON_KEY_BLOCK=$'    <key>CFBundleIconFile</key>\n    <string>AppIcon</string>'
      break
    fi
  fi
done

cat > "$CONTENTS_DIR/Info.plist" <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleDevelopmentRegion</key>
    <string>zh_CN</string>
    <key>CFBundleDisplayName</key>
    <string>T3CodeTray</string>
    <key>CFBundleExecutable</key>
    <string>T3CodeTray</string>
    <key>CFBundleIdentifier</key>
    <string>com.t3codetray.app</string>
    <key>CFBundleInfoDictionaryVersion</key>
    <string>6.0</string>
    <key>CFBundleName</key>
    <string>T3CodeTray</string>
    <key>CFBundlePackageType</key>
    <string>APPL</string>
    <key>CFBundleShortVersionString</key>
    <string>0.4.0</string>
    <key>CFBundleVersion</key>
    <string>4</string>
    <key>LSMinimumSystemVersion</key>
    <string>12.0</string>
    <key>LSUIElement</key>
    <true/>
    <key>NSHighResolutionCapable</key>
    <true/>
${ICON_KEY_BLOCK}
</dict>
</plist>
EOF

if command -v codesign >/dev/null 2>&1; then
  codesign --force --deep --sign - "$APP_BUNDLE" >/dev/null 2>&1 || true
fi

echo "Build succeeded: $APP_BUNDLE"
