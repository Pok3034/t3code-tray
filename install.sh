#!/usr/bin/env bash
set -euo pipefail

REPO="Pok3034/t3code-tray"
REF="main"
SOURCE_DIR=""
INSTALL_USER=false
USER_FLAG_EXPLICIT=false
AUTOSTART_ARG="--autostart-t3"
BIND_ARG="--bind-t3"
NO_LAUNCH=false
DO_UNINSTALL=false

while [[ $# -gt 0 ]]; do
  case "$1" in
    --repo)
      REPO="${2:-}"
      shift 2
      ;;
    --ref)
      REF="${2:-}"
      shift 2
      ;;
    --source-dir)
      SOURCE_DIR="${2:-}"
      shift 2
      ;;
    --user)
      INSTALL_USER=true
      USER_FLAG_EXPLICIT=true
      shift
      ;;
    --no-autostart)
      AUTOSTART_ARG="--disable-autostart"
      shift
      ;;
    --autostart-tray)
      AUTOSTART_ARG="--autostart-tray"
      shift
      ;;
    --autostart-t3)
      AUTOSTART_ARG="--autostart-t3"
      shift
      ;;
    --no-bind-t3)
      BIND_ARG="--no-bind-t3"
      shift
      ;;
    --bind-t3)
      BIND_ARG="--bind-t3"
      shift
      ;;
    --no-launch)
      NO_LAUNCH=true
      shift
      ;;
    --uninstall)
      DO_UNINSTALL=true
      shift
      ;;
    -h|--help)
      echo "用法：$0 [--user] [--autostart-t3 | --autostart-tray | --no-autostart] [--bind-t3 | --no-bind-t3] [--no-launch] [--uninstall] [--repo owner/repo] [--ref branch]"
      exit 0
      ;;
    *)
      echo "未知参数：$1（使用 --help 查看用法）" >&2
      exit 1
      ;;
  esac
done

if [[ "$(uname -s)" != "Darwin" ]]; then
  echo "错误：install.sh 仅支持 macOS（Windows 请使用 install.ps1）。" >&2
  exit 1
fi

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

uninstall_target_dir() {
  local target_dir="$1"
  local target_app="$target_dir/T3CodeTray.app"
  local target_bin="$target_app/Contents/MacOS/T3CodeTray"
  local plist_dir="$HOME/Library/LaunchAgents"
  local gui_domain="gui/$(id -u)"

  if plist_targets_bin "$plist_dir/com.t3codetray.agent.plist" "$target_bin"; then
    launchctl bootout "$gui_domain" "$plist_dir/com.t3codetray.agent.plist" >/dev/null 2>&1 || true
    rm -f "$plist_dir/com.t3codetray.agent.plist"
  fi
  if plist_targets_bin "$plist_dir/com.t3codetray.watch.plist" "$target_bin"; then
    launchctl bootout "$gui_domain" "$plist_dir/com.t3codetray.watch.plist" >/dev/null 2>&1 || true
    rm -f "$plist_dir/com.t3codetray.watch.plist"
  fi

  stop_owned_tray_process "$target_bin"
  rm -rf "$target_app"
}

if [[ "$DO_UNINSTALL" == true ]]; then
  if [[ "$USER_FLAG_EXPLICIT" == true ]]; then
    uninstall_target_dir "$HOME/Applications"
    echo "[T3CodeTray] 卸载完成，已移除 $HOME/Applications/T3CodeTray.app 及归属配置。"
  else
    uninstall_target_dir "/Applications"
    uninstall_target_dir "$HOME/Applications"
    echo "[T3CodeTray] 卸载完成，已移除应用、开机自启与联动启动配置。"
  fi
  exit 0
fi

if ! command -v swiftc >/dev/null 2>&1; then
  echo "错误：未找到 swiftc 编译器，请先在终端运行：xcode-select --install" >&2
  exit 1
fi

TMP_DIR=""
cleanup() {
  if [[ -n "$TMP_DIR" && -d "$TMP_DIR" ]]; then
    rm -rf "$TMP_DIR"
  fi
}
trap cleanup EXIT

REPO_ROOT=""
SCRIPT_PATH="${BASH_SOURCE[0]:-}"
if [[ -n "$SOURCE_DIR" ]]; then
  REPO_ROOT="$(cd "$SOURCE_DIR" && pwd)"
elif [[ -n "$SCRIPT_PATH" && -f "$SCRIPT_PATH" ]]; then
  CANDIDATE_ROOT="$(cd "$(dirname "$SCRIPT_PATH")" && pwd)"
  if [[ -f "$CANDIDATE_ROOT/macos/scripts/install-macos.sh" ]]; then
    REPO_ROOT="$CANDIDATE_ROOT"
  fi
fi

if [[ -z "$REPO_ROOT" ]]; then
  TMP_DIR="$(mktemp -d "${TMPDIR:-/tmp}/t3code_tray_install.XXXXXX")"
  TAR_URL="https://github.com/${REPO}/archive/refs/heads/${REF}.tar.gz"
  echo "[T3CodeTray] 正在从 GitHub 下载源码：${TAR_URL}"
  curl -fsSL "$TAR_URL" | tar -xz -C "$TMP_DIR"
  REPO_ROOT="$(find "$TMP_DIR" -mindepth 1 -maxdepth 1 -type d | head -n 1 || true)"
  if [[ -z "$REPO_ROOT" || ! -f "$REPO_ROOT/macos/scripts/install-macos.sh" ]]; then
    echo "错误：下载或解压源码失败，未找到 macos/scripts/install-macos.sh。" >&2
    exit 1
  fi
fi

INSTALL_ARGS=("$AUTOSTART_ARG" "$BIND_ARG")
if [[ "$INSTALL_USER" == true ]]; then
  INSTALL_ARGS+=("--user")
fi
if [[ "$NO_LAUNCH" == true ]]; then
  INSTALL_ARGS+=("--no-launch")
fi

bash "$REPO_ROOT/macos/scripts/install-macos.sh" "${INSTALL_ARGS[@]}"
echo ""
echo "部署完成！如需卸载，请运行："
echo "  curl -fsSL https://raw.githubusercontent.com/${REPO}/${REF}/install.sh | bash -s -- --uninstall"
