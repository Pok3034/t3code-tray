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
CUSTOM_T3_HOME="${T3CODE_HOME:-}"
T3_HOME_DIR="${CUSTOM_T3_HOME:-$HOME/.t3}"
RUNTIME_JSON_PATH="$T3_HOME_DIR/userdata/server-runtime.json"
GUI_DOMAIN="gui/$(id -u)"

xml_escape() {
  printf '%s' "$1" | sed \
    -e 's/&/\&amp;/g' \
    -e 's/</\&lt;/g' \
    -e 's/>/\&gt;/g' \
    -e 's/"/\&quot;/g' \
    -e "s/'/\\&apos;/g"
}

write_validated_plist() {
  local dest="$1"
  local content="$2"
  local tmp="${dest}.tmp.$$"
  mkdir -p "$(dirname "$dest")"
  printf '%s\n' "$content" > "$tmp"
  if ! plutil -lint "$tmp" >/dev/null 2>&1; then
    rm -f "$tmp"
    echo "错误：生成的 LaunchAgent plist 校验失败：$dest" >&2
    exit 1
  fi
  mv -f "$tmp" "$dest"
}

plist_targets_bin() {
  local plist="$1"
  local target_bin="$2"
  if [[ ! -f "$plist" ]]; then
    return 1
  fi
  local first_arg
  first_arg="$(/usr/libexec/PlistBuddy -c "Print :ProgramArguments:0" "$plist" 2>/dev/null || true)"
  [[ "$first_arg" == "$target_bin" ]]
}

stop_owned_tray_process() {
  local target_bin="$1"
  local uid
  uid="$(id -u)"
  local line pid cmd killed_any=false
  while IFS= read -r line; do
    [[ -z "$line" ]] && continue
    pid="${line%% *}"
    cmd="${line#* }"
    cmd="${cmd#"${cmd%%[![:space:]]*}"}"
    if [[ "$cmd" == "$target_bin" || "$cmd" == "$target_bin -"* ]]; then
      kill "$pid" >/dev/null 2>&1 || true
      killed_any=true
    fi
  done < <(ps -u "$uid" -o pid=,args= 2>/dev/null | sed 's/^[[:space:]]*//')
  if [[ "$killed_any" == true ]]; then
    sleep 0.3
  fi
}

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
  if plist_targets_bin "$PLIST_PATH" "$TARGET_BIN"; then
    launchctl bootout "$GUI_DOMAIN" "$PLIST_PATH" >/dev/null 2>&1 || true
    rm -f "$PLIST_PATH"
  fi
  if plist_targets_bin "$WATCH_PLIST_PATH" "$TARGET_BIN"; then
    launchctl bootout "$GUI_DOMAIN" "$WATCH_PLIST_PATH" >/dev/null 2>&1 || true
    rm -f "$WATCH_PLIST_PATH"
  fi
  stop_owned_tray_process "$TARGET_BIN"
  rm -rf "$TARGET_APP"
  echo "[已卸载] 已移除 $TARGET_APP 及归属该安装的开机自启与联动配置。"
  exit 0
fi

bash "$SCRIPT_DIR/build.sh"

mkdir -p "$INSTALL_DIR"
STAGED_APP="${TARGET_APP}.staging.$$"
BACKUP_APP="${TARGET_APP}.rollback.$$"
rm -rf "$STAGED_APP" "$BACKUP_APP"
cp -R "$BUILD_APP" "$STAGED_APP"

stop_owned_tray_process "$TARGET_BIN"

HAD_EXISTING=false
if [[ -e "$TARGET_APP" ]]; then
  mv "$TARGET_APP" "$BACKUP_APP"
  HAD_EXISTING=true
fi

if ! mv "$STAGED_APP" "$TARGET_APP" || [[ ! -x "$TARGET_BIN" ]]; then
  rm -rf "$TARGET_APP" "$STAGED_APP"
  if [[ "$HAD_EXISTING" == true && -e "$BACKUP_APP" ]]; then
    mv "$BACKUP_APP" "$TARGET_APP"
  fi
  echo "错误：替换 $TARGET_APP 失败，已回滚到旧版本。" >&2
  exit 1
fi
rm -rf "$BACKUP_APP"
echo "[已安装] $TARGET_APP"

ESCAPED_TARGET_BIN="$(xml_escape "$TARGET_BIN")"
ESCAPED_RUNTIME_JSON="$(xml_escape "$RUNTIME_JSON_PATH")"
ENV_BLOCK=""
if [[ -n "$CUSTOM_T3_HOME" ]]; then
  ESCAPED_T3_HOME="$(xml_escape "$CUSTOM_T3_HOME")"
  ENV_BLOCK="
    <key>EnvironmentVariables</key>
    <dict>
        <key>T3CODE_HOME</key>
        <string>${ESCAPED_T3_HOME}</string>
    </dict>"
fi

if [[ "$AUTOSTART_MODE" == "disable" ]]; then
  if plist_targets_bin "$PLIST_PATH" "$TARGET_BIN"; then
    launchctl bootout "$GUI_DOMAIN" "$PLIST_PATH" >/dev/null 2>&1 || true
    rm -f "$PLIST_PATH"
    echo "[已关闭开机自启] 已移除 $PLIST_PATH"
  fi
elif [[ "$AUTOSTART_MODE" == "t3" || "$AUTOSTART_MODE" == "tray" ]]; then
  if [[ "$AUTOSTART_MODE" == "t3" ]]; then
    ARGS_BLOCK="        <string>${ESCAPED_TARGET_BIN}</string>
        <string>--launch</string>"
  else
    ARGS_BLOCK="        <string>${ESCAPED_TARGET_BIN}</string>"
  fi

  AGENT_PLIST_CONTENT="<?xml version=\"1.0\" encoding=\"UTF-8\"?>
<!DOCTYPE plist PUBLIC \"-//Apple//DTD PLIST 1.0//EN\" \"http://www.apple.com/DTDs/PropertyList-1.0.dtd\">
<plist version=\"1.0\">
<dict>
    <key>Label</key>
    <string>com.t3codetray.agent</string>
    <key>ProgramArguments</key>
    <array>
${ARGS_BLOCK}
    </array>${ENV_BLOCK}
    <key>RunAtLoad</key>
    <true/>
    <key>KeepAlive</key>
    <false/>
</dict>
</plist>"
  write_validated_plist "$PLIST_PATH" "$AGENT_PLIST_CONTENT"
  echo "[已开启开机自启] $PLIST_PATH"
fi

if [[ "$BIND_T3" == true ]]; then
  WATCH_PLIST_CONTENT="<?xml version=\"1.0\" encoding=\"UTF-8\"?>
<!DOCTYPE plist PUBLIC \"-//Apple//DTD PLIST 1.0//EN\" \"http://www.apple.com/DTDs/PropertyList-1.0.dtd\">
<plist version=\"1.0\">
<dict>
    <key>Label</key>
    <string>com.t3codetray.watch</string>
    <key>LimitLoadToSessionType</key>
    <string>Aqua</string>
    <key>ProgramArguments</key>
    <array>
        <string>${ESCAPED_TARGET_BIN}</string>
        <string>--if-t3-running</string>
    </array>${ENV_BLOCK}
    <key>WatchPaths</key>
    <array>
        <string>${ESCAPED_RUNTIME_JSON}</string>
    </array>
    <key>RunAtLoad</key>
    <false/>
    <key>KeepAlive</key>
    <false/>
    <key>ThrottleInterval</key>
    <integer>2</integer>
</dict>
</plist>"
  write_validated_plist "$WATCH_PLIST_PATH" "$WATCH_PLIST_CONTENT"
  launchctl bootout "$GUI_DOMAIN" "$WATCH_PLIST_PATH" >/dev/null 2>&1 || true
  launchctl bootstrap "$GUI_DOMAIN" "$WATCH_PLIST_PATH"
  echo "[已启用联动启动] 打开 T3 Code 时将自动启动 T3CodeTray（$WATCH_PLIST_PATH）"
else
  if plist_targets_bin "$WATCH_PLIST_PATH" "$TARGET_BIN"; then
    launchctl bootout "$GUI_DOMAIN" "$WATCH_PLIST_PATH" >/dev/null 2>&1 || true
    rm -f "$WATCH_PLIST_PATH"
    echo "[已关闭联动启动] 已移除 $WATCH_PLIST_PATH"
  fi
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
