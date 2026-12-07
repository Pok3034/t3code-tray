#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
MACOS_DIR="$(cd "$SCRIPT_DIR/.." && pwd)"
APP_BUNDLE="$MACOS_DIR/dist/T3CodeTray.app"
APP_BIN="$APP_BUNDLE/Contents/MacOS/T3CodeTray"
TRAY_ONLY=false

for arg in "$@"; do
  case "$arg" in
    --tray-only)
      TRAY_ONLY=true
      ;;
    *)
      echo "未知参数：$arg（支持 --tray-only）" >&2
      exit 1
      ;;
  esac
done

if [[ ! -x "$APP_BIN" ]]; then
  echo "[T3CodeTray] 未找到已编译应用，正在自动编译..."
  bash "$SCRIPT_DIR/build.sh"
fi

if [[ "$TRAY_ONLY" == true ]]; then
  open "$APP_BUNDLE"
  echo "[T3CodeTray] 已启动菜单栏图标：$APP_BUNDLE"
else
  open "$APP_BUNDLE" --args --launch
  echo "[T3CodeTray] 已一键启动菜单栏图标并唤起 T3 Code：$APP_BUNDLE"
fi
