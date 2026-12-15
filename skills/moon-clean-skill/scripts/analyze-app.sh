#!/usr/bin/env bash
# Read-only report for one exact macOS .app bundle and verified related paths.

set -euo pipefail

TARGET=""
SAVE=0
REDACT=0

usage() {
  cat <<'EOF'
Usage: analyze-app.sh <path-to-app> [--save] [--redact]

  --save     Save a private report under $MOON_CLEAN_REPORT_DIR
  --redact   Hide the app identity and local paths

The report only checks exact bundle-id and app-name paths. It never deletes.
EOF
}

while [ "$#" -gt 0 ]; do
  case "$1" in
    --save) SAVE=1; shift ;;
    --redact) REDACT=1; shift ;;
    -h|--help) usage; exit 0 ;;
    -*) echo "unknown option: $1 (see --help)" >&2; exit 1 ;;
    *)
      [ -z "$TARGET" ] || { echo "only one app may be provided" >&2; exit 1; }
      TARGET="$1"
      shift
      ;;
  esac
done

[ -n "$TARGET" ] || { usage >&2; exit 1; }
[ -d "$TARGET" ] || { echo "app not found: $TARGET" >&2; exit 1; }
case "$TARGET" in *.app) ;; *) echo "target must be a .app bundle: $TARGET" >&2; exit 1 ;; esac

TARGET="$(cd "$TARGET" && pwd -P)"
PLIST="$TARGET/Contents/Info.plist"
REPORT_DIR="${MOON_CLEAN_REPORT_DIR:-$HOME/.moon-clean/reports}"
TS="$(date +%Y%m%d-%H%M%S)"
umask 077

metadata_value() {
  local key="$1" value=""
  if [ -f "$PLIST" ]; then
    value="$(/usr/libexec/PlistBuddy -c "Print:$key" "$PLIST" 2>/dev/null || true)"
  fi
  [ -n "$value" ] && printf '%s' "$value" || printf 'unknown'
}

human_kb() {
  awk -v kb="$1" 'BEGIN {
    if (kb >= 1073741824) printf "%.1fT", kb / 1073741824;
    else if (kb >= 1048576) printf "%.1fG", kb / 1048576;
    else if (kb >= 1024) printf "%.1fM", kb / 1024;
    else printf "%dK", kb;
  }'
}

path_kb() {
  local output
  output="$(du -sk "$1" 2>/dev/null || true)"
  printf '%s\n' "$output" | awk 'NR==1 {print $1+0}'
}

APP_NAME="$(basename "$TARGET" .app)"
BUNDLE_ID="$(metadata_value CFBundleIdentifier)"
VERSION="$(metadata_value CFBundleShortVersionString)"
EXECUTABLE="$(metadata_value CFBundleExecutable)"
APP_KB="$(path_kb "$TARGET")"
RUNNING="unknown"
if [ "$EXECUTABLE" != "unknown" ] && command -v pgrep >/dev/null 2>&1; then
  RUNNING="no"
  pgrep -x "$EXECUTABLE" >/dev/null 2>&1 && RUNNING="yes"
fi

CANDIDATE_COUNT=0
CANDIDATE_CLASSES=()
CANDIDATE_SIZES=()
CANDIDATE_PATHS=()
CANDIDATE_REASONS=()

add_candidate() {
  local class="$1" path="$2" reason="$3" kb
  [ -e "$path" ] || return 0
  kb="$(path_kb "$path")"
  CANDIDATE_CLASSES[$CANDIDATE_COUNT]="$class"
  CANDIDATE_SIZES[$CANDIDATE_COUNT]="$kb"
  CANDIDATE_PATHS[$CANDIDATE_COUNT]="$path"
  CANDIDATE_REASONS[$CANDIDATE_COUNT]="$reason"
  CANDIDATE_COUNT=$((CANDIDATE_COUNT + 1))
}

if [ "$BUNDLE_ID" != "unknown" ]; then
  add_candidate "rebuildable" "$HOME/Library/Caches/$BUNDLE_ID" "cache identified by exact bundle id"
  add_candidate "review" "$HOME/Library/Logs/$BUNDLE_ID" "logs identified by exact bundle id"
  add_candidate "review" "$HOME/Library/Preferences/$BUNDLE_ID.plist" "preferences; removing resets settings"
  add_candidate "review" "$HOME/Library/Saved Application State/$BUNDLE_ID.savedState" "saved window and session state"
  add_candidate "user-data" "$HOME/Library/Containers/$BUNDLE_ID" "sandbox container may contain user data"
fi
add_candidate "user-data" "$HOME/Library/Application Support/$APP_NAME" "application support may contain user data"

report() {
  local index class kb path reason shown_name shown_bundle shown_path
  if [ "$REDACT" -eq 1 ]; then
    shown_name="<redacted-app>"
    shown_bundle="<redacted-bundle-id>"
    shown_path="<redacted-app-path>"
  else
    shown_name="$APP_NAME"
    shown_bundle="$BUNDLE_ID"
    shown_path="$TARGET"
  fi

  echo "Moon Clean App Report — read only ($(date '+%Y-%m-%d %H:%M'))"
  echo "Application: $shown_name"
  echo "Path: $shown_path"
  echo "Bundle ID: $shown_bundle"
  echo "Version: $([ "$REDACT" -eq 1 ] && printf '<redacted>' || printf '%s' "$VERSION")"
  echo "Bundle footprint: $(human_kb "$APP_KB")"
  echo "Running: $([ "$REDACT" -eq 1 ] && printf '<redacted>' || printf '%s' "$RUNNING")"
  echo "Privacy: $([ "$REDACT" -eq 1 ] && printf 'redacted inventory' || printf 'local-only report; review before sharing')"
  echo "Note: related paths are exact-name candidates, not proof they are safe to delete. No deletion performed."
  echo
  echo "## Exact related-path candidates"
  if [ "$CANDIDATE_COUNT" -eq 0 ]; then
    echo "  none found"
    return
  fi
  for ((index = 0; index < CANDIDATE_COUNT; index++)); do
    class="${CANDIDATE_CLASSES[$index]}"
    kb="${CANDIDATE_SIZES[$index]}"
    path="${CANDIDATE_PATHS[$index]}"
    reason="${CANDIDATE_REASONS[$index]}"
    if [ "$REDACT" -eq 1 ]; then path="candidate-$(printf '%02d' "$((index + 1))")"; fi
    printf '  %-12s %8s  %s\n' "$class" "$(human_kb "$kb")" "$path"
    printf '  %-12s %8s  %s\n' "" "" "$reason"
  done
  echo
  echo "Classification: rebuildable = lower risk after confirmation; review = settings/state; user-data = never auto-delete."
}

if [ "$SAVE" -eq 1 ]; then
  mkdir -p -m 700 "$REPORT_DIR"
  OUT="$REPORT_DIR/app-$TS.txt"
  [ ! -e "$OUT" ] || OUT="$REPORT_DIR/app-$TS-$$.txt"
  report | tee "$OUT"
  chmod 600 "$OUT"
  echo
  if [ "$REDACT" -eq 1 ]; then echo "Report saved privately."; else echo "Report saved: $OUT"; fi
else
  report
fi
