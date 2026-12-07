#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
MACOS_DIR="$(cd "$SCRIPT_DIR/.." && pwd)"
BUILD_APP="$MACOS_DIR/dist/T3CodeTray.app"
INSTALL_DIR="/Applications"
AUTOSTART_MODE=""
BIND_T3=true
DO_LAUNCH=true
DO_UNINSTALL=false
PLIST_DIR="$HOME/Library/LaunchAgents"
PLIST_PATH="$PLIST_DIR/com.t3codetray.agent.plist"
WATCH_PLIST_PATH="$PLIST_DIR/com.t3codetray.watch.plist"
T3_HOME_DIR="${T3CODE_HOME:-$HOME/.t3}"
RUNTIME_JSON_PATH="$T3_HOME_DIR/userdata/server-runtime.json"
GUI_DOMAIN="gui/$(id -u)"

for arg in "$@"; do
  case "$arg" in
    --user)
      INSTALL_DIR="$HOME/Applications"
      ;;
    --autostart-t3)
      AUTOSTART_MODE="t3"
      ;;
    --autostart-tray)
      AUTOSTART_MODE="tray"
      ;;
    --disable-autostart)
      AUTOSTART_MODE="disable"
      ;;
    --bind-t3)
      BIND_T3=true
      ;;
    --no-bind-t3)
      BIND_T3=false
      ;;
    --no-launch)
      DO_LAUNCH=false
      ;;
    --uninstall)
      DO_UNINSTALL=true
      ;;
    *)
      echo "用法：$0 [--user] [--autostart-t3 | --autostart-tray | --disable-autostart] [--bind-t3 | --no-bind-t3] [--no-launch] [--uninstall]" >&2
      exit 1
      ;;
  esac
done

if [[ "$(uname -s)" != "Darwin" ]]; then
  echo "错误：macos/scripts/install-macos.sh 需要在 macOS 上运行。" >&2
  exit 1
fi

TARGET_APP="$INSTALL_DIR/T3CodeTray.app"
TARGET_BIN="$TARGET_APP/Contents/MacOS/T3CodeTray"

if [[ "$DO_UNINSTALL" == true ]]; then
  launchctl bootout "$GUI_DOMAIN" "$PLIST_PATH" >/dev/null 2>&1 || true
  launchctl bootout "$GUI_DOMAIN" "$WATCH_PLIST_PATH" >/dev/null 2>&1 || true
  rm -f "$PLIST_PATH" "$WATCH_PLIST_PATH"
  pkill -x T3CodeTray >/dev/null 2>&1 || true
  rm -rf "/Applications/T3CodeTray.app" "$HOME/Applications/T3CodeTray.app"
  echo "[已卸载] 已移除 T3CodeTray.app、开机自启与 T3 联动启动配置。"
  exit 0
fi

bash "$SCRIPT_DIR/build.sh"

pkill -x T3CodeTray >/dev/null 2>&1 || true
mkdir -p "$INSTALL_DIR"
rm -rf "$TARGET_APP"
cp -R "$BUILD_APP" "$TARGET_APP"
echo "[已安装] $TARGET_APP"

if [[ "$AUTOSTART_MODE" == "disable" ]]; then
  launchctl bootout "$GUI_DOMAIN" "$PLIST_PATH" >/dev/null 2>&1 || true
  rm -f "$PLIST_PATH"
  echo "[已关闭开机自启] 已移除 $PLIST_PATH"
elif [[ "$AUTOSTART_MODE" == "t3" || "$AUTOSTART_MODE" == "tray" ]]; then
  mkdir -p "$PLIST_DIR"
  if [[ "$AUTOSTART_MODE" == "t3" ]]; then
    ARGS_BLOCK="        <string>${TARGET_BIN}</string>
        <string>--launch</string>"
  else
    ARGS_BLOCK="        <string>${TARGET_BIN}</string>"
  fi

  cat > "$PLIST_PATH" <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>Label</key>
    <string>com.t3codetray.agent</string>
    <key>ProgramArguments</key>
    <array>
${ARGS_BLOCK}
    </array>
    <key>RunAtLoad</key>
    <true/>
    <key>KeepAlive</key>
    <false/>
</dict>
</plist>
EOF
  echo "[已开启开机自启] $PLIST_PATH"
fi

if [[ "$BIND_T3" == true ]]; then
  mkdir -p "$PLIST_DIR"
  cat > "$WATCH_PLIST_PATH" <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>Label</key>
    <string>com.t3codetray.watch</string>
    <key>LimitLoadToSessionType</key>
    <string>Aqua</string>
    <key>ProgramArguments</key>
    <array>
        <string>${TARGET_BIN}</string>
        <string>--if-t3-running</string>
    </array>
    <key>WatchPaths</key>
    <array>
        <string>${RUNTIME_JSON_PATH}</string>
    </array>
    <key>RunAtLoad</key>
    <false/>
    <key>KeepAlive</key>
    <false/>
    <key>ThrottleInterval</key>
    <integer>2</integer>
</dict>
</plist>
EOF
  launchctl bootout "$GUI_DOMAIN" "$WATCH_PLIST_PATH" >/dev/null 2>&1 || true
  launchctl bootstrap "$GUI_DOMAIN" "$WATCH_PLIST_PATH"
  echo "[已启用联动启动] 打开 T3 Code 时将自动启动 T3CodeTray（$WATCH_PLIST_PATH）"
else
  launchctl bootout "$GUI_DOMAIN" "$WATCH_PLIST_PATH" >/dev/null 2>&1 || true
  rm -f "$WATCH_PLIST_PATH"
  echo "[已关闭联动启动] 已移除 $WATCH_PLIST_PATH"
fi

if [[ "$DO_LAUNCH" == true ]]; then
  if [[ "$AUTOSTART_MODE" == "t3" ]]; then
    open "$TARGET_APP" --args --launch
    echo "[已启动] T3CodeTray 与 T3 Code"
  else
    open "$TARGET_APP"
    echo "[已启动] T3CodeTray 菜单栏图标"
  fi
fi
