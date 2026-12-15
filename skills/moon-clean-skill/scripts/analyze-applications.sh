#!/usr/bin/env bash
# Read-only inventory for .app bundles under an Applications directory.

set -euo pipefail

TARGET="/Applications"
SAVE=0
REDACT=0
TARGET_SET=0

usage() {
  cat <<'EOF'
Usage: analyze-applications.sh [applications-dir] [--save] [--redact]

  applications-dir  Directory to scan recursively (default: /Applications)
  --save             Save a private report under $MOON_CLEAN_REPORT_DIR
  --redact           Hide app names, versions, bundle IDs, and absolute paths
EOF
}

for arg in "$@"; do
  case "$arg" in
    --save) SAVE=1 ;;
    --redact) REDACT=1 ;;
    -h|--help) usage; exit 0 ;;
    -*) echo "unknown option: $arg (see --help)" >&2; exit 1 ;;
    *)
      if [ "$TARGET_SET" -eq 1 ]; then
        echo "only one applications directory may be provided" >&2
        exit 1
      fi
      TARGET="$arg"
      TARGET_SET=1
      ;;
  esac
done

[ -d "$TARGET" ] || { echo "directory not found: $TARGET" >&2; exit 1; }
TARGET="$(cd "$TARGET" && pwd -P)"
REPORT_DIR="${MOON_CLEAN_REPORT_DIR:-$HOME/.moon-clean/reports}"
TS="$(date +%Y%m%d-%H%M%S)"
umask 077

TMP="$(mktemp "${TMPDIR:-/tmp}/moon-clean-apps.XXXXXX")"
APP_LIST="$TMP.apps"
FIND_ERRORS="$TMP.errors"
trap 'rm -f "$TMP" "$APP_LIST" "$FIND_ERRORS"' EXIT

safe_field() {
  printf '%s' "$1" | tr '\t\r\n' '   '
}

human_kb() {
  awk -v kb="$1" 'BEGIN {
    if (kb >= 1073741824) printf "%.1fT", kb / 1073741824;
    else if (kb >= 1048576) printf "%.1fG", kb / 1048576;
    else if (kb >= 1024) printf "%.1fM", kb / 1024;
    else printf "%dK", kb;
  }'
}

metadata_value() {
  local app="$1" key="$2" plist="$1/Contents/Info.plist" value="" attribute=""
  if [ -f "$plist" ]; then
    value="$(/usr/libexec/PlistBuddy -c "Print:$key" "$plist" 2>/dev/null || true)"
  fi
  if [ -z "$value" ]; then
    case "$key" in
      CFBundleIdentifier) attribute="kMDItemCFBundleIdentifier" ;;
      CFBundleShortVersionString) attribute="kMDItemVersion" ;;
    esac
    if [ -n "$attribute" ] && command -v mdls >/dev/null 2>&1; then
      value="$(mdls -raw -name "$attribute" "$app" 2>/dev/null || true)"
      [ "$value" != "(null)" ] || value=""
    fi
  fi
  [ -n "$value" ] && printf '%s' "$value" || printf 'unknown'
}

spotlight_value() {
  local app="$1" attribute="$2" value
  if command -v mdls >/dev/null 2>&1; then
    value="$(mdls -raw -name "$attribute" "$app" 2>/dev/null || true)"
    [ "$value" != "(null)" ] || value=""
  else
    value=""
  fi
  [ -n "$value" ] && printf '%s' "$value" || printf 'unknown'
}

COUNT=0
TOTAL_KB=0
UNREADABLE=0
SCAN_WARNINGS=0
if ! find "$TARGET" -type d -name '*.app' -prune -print0 > "$APP_LIST" 2> "$FIND_ERRORS"; then
  SCAN_WARNINGS=1
fi
while IFS= read -r -d '' app; do
  if du_output="$(du -sk "$app" 2>/dev/null)"; then
    kb="$(printf '%s\n' "$du_output" | awk 'NR==1 {print $1}')"
    kb="${kb:-0}"
    size_status="measured"
    TOTAL_KB=$((TOTAL_KB + kb))
  else
    kb=0
    size_status="unreadable"
    UNREADABLE=$((UNREADABLE + 1))
  fi
  printf '%012d\t%s\t%s\n' "$kb" "$size_status" "$(safe_field "$app")" >> "$TMP"
  COUNT=$((COUNT + 1))
done < "$APP_LIST"

report() {
  echo "Moon Clean Applications Report — read only ($(date '+%Y-%m-%d %H:%M'))"
  echo "Target: $([ "$REDACT" -eq 1 ] && printf '<redacted>' || printf '%s' "$TARGET")"
  echo "Privacy: $([ "$REDACT" -eq 1 ] && printf 'redacted inventory' || printf 'local-only inventory; review before sharing')"
  echo "Apps: $COUNT"
  echo "Measured app footprint: $(human_kb "$TOTAL_KB")"
  echo "Unreadable app bundles: $UNREADABLE"
  echo "Scan warnings: $SCAN_WARNINGS"
  echo "Note: footprint is not guaranteed reclaimable space; no deletion performed."
  echo
  printf '  %-8s %-30s %-14s %-10s %-8s %-8s %-34s %s\n' "Size" "Application" "Version" "Last used" "Uses" "Running" "Bundle ID" "Path"

  index=0
  while IFS=$'\t' read -r padded_kb size_status app; do
    kb=$((10#$padded_kb))
    index=$((index + 1))
    if [ "$REDACT" -eq 1 ]; then
      name="app-$(printf '%03d' "$index")"
      version="hidden"
      bundle_id="hidden"
      last_used="hidden"
      use_count="hidden"
      running="hidden"
      shown_path="hidden"
    else
      name="$(basename "$app" .app)"
      version="$(metadata_value "$app" CFBundleShortVersionString)"
      bundle_id="$(metadata_value "$app" CFBundleIdentifier)"
      executable="$(metadata_value "$app" CFBundleExecutable)"
      last_used="$(spotlight_value "$app" kMDItemLastUsedDate)"
      [ "$last_used" = "unknown" ] || last_used="${last_used:0:10}"
      use_count="$(spotlight_value "$app" kMDItemUseCount)"
      running="no"
      if [ "$executable" != "unknown" ] && command -v pgrep >/dev/null 2>&1 && pgrep -x "$executable" >/dev/null 2>&1; then
        running="yes"
      fi
      shown_path="$app"
    fi
    if [ "$size_status" = "unreadable" ]; then shown_size="unknown"; else shown_size="$(human_kb "$kb")"; fi
    printf '  %-8s %-30.30s %-14.14s %-10s %-8s %-8s %-34.34s %s\n' \
      "$shown_size" "$name" "$version" "$last_used" "$use_count" "$running" "$bundle_id" "$shown_path"
  done < <(sort -nr "$TMP")
}

if [ "$SAVE" -eq 1 ]; then
  mkdir -p -m 700 "$REPORT_DIR"
  OUT="$REPORT_DIR/applications-$TS.txt"
  [ ! -e "$OUT" ] || OUT="$REPORT_DIR/applications-$TS-$$.txt"
  report | tee "$OUT"
  chmod 600 "$OUT"
  echo
  if [ "$REDACT" -eq 1 ]; then
    echo "Report saved privately."
  else
    echo "Report saved: $OUT"
  fi
else
  report
fi
