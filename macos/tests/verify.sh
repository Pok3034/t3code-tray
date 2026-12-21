#!/usr/bin/env bash
set -euo pipefail

TESTS_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
MACOS_DIR="$(cd "$TESTS_DIR/.." && pwd)"
APP_BUNDLE="$MACOS_DIR/dist/T3CodeTray.app"
APP_BIN="$APP_BUNDLE/Contents/MacOS/T3CodeTray"
TEST_BIN="$(mktemp "${TMPDIR:-/tmp}/t3inspector_tests.XXXXXX")"
PID1=""
PID2=""

cleanup() {
  if [[ -n "$PID2" ]]; then
    kill "$PID2" 2>/dev/null || true
    wait "$PID2" 2>/dev/null || true
  fi
  if [[ -n "$PID1" ]]; then
    kill "$PID1" 2>/dev/null || true
    wait "$PID1" 2>/dev/null || true
  fi
  rm -f "$TEST_BIN"
}
trap cleanup EXIT

echo "=== 1. Build macOS T3CodeTray.app ==="
bash "$MACOS_DIR/scripts/build.sh"

echo "=== 2. Validate Info.plist & bundle layout ==="
if [[ ! -x "$APP_BIN" ]]; then
  echo "FAIL: Missing executable $APP_BIN" >&2
  exit 1
fi
plutil -lint "$APP_BUNDLE/Contents/Info.plist"

echo "=== 3. Compile and run T3Inspector Swift unit & counterexample tests ==="
swiftc \
  -framework Foundation \
  -o "$TEST_BIN" \
  "$MACOS_DIR/src/T3Inspector.swift" \
  "$TESTS_DIR/T3InspectorTests.swift"
"$TEST_BIN"

echo "=== 4. Smoke test single-instance lock ==="
if pgrep -x T3CodeTray >/dev/null 2>&1; then
  echo "SKIP smoke test: T3CodeTray is already running."
  exit 0
fi

"$APP_BIN" >/dev/null 2>&1 &
PID1=$!
sleep 1
if ! kill -0 "$PID1" 2>/dev/null; then
  echo "FAIL: Primary T3CodeTray instance exited unexpectedly" >&2
  exit 1
fi
echo "PASS: Primary instance stayed alive (PID $PID1)"

"$APP_BIN" >/dev/null 2>&1 &
PID2=$!
WAITED=0
while kill -0 "$PID2" 2>/dev/null; do
  if [[ "$WAITED" -ge 50 ]]; then
    kill -9 "$PID2" 2>/dev/null || true
    echo "FAIL: Second instance timed out instead of exiting under single-instance lock" >&2
    exit 1
  fi
  sleep 0.1
  WAITED=$((WAITED + 1))
done

set +e
wait "$PID2"
EXIT2=$?
set -e
PID2=""

if [[ "$EXIT2" -ne 0 ]]; then
  echo "FAIL: Second instance exited with code $EXIT2" >&2
  exit 1
fi
echo "PASS: Second instance exited cleanly via single-instance lock"

echo "ALL MACOS VERIFICATIONS PASSED."
