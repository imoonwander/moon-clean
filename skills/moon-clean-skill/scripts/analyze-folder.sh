#!/usr/bin/env bash
# Read-only structural report for one user-selected directory.

set -euo pipefail

TARGET=""
TOP=15
SAVE=0
REDACT=0

usage() {
  cat <<'EOF'
Usage: analyze-folder.sh <directory> [--top N] [--save] [--redact]

  --top N    Number of largest children/files to show (default: 15)
  --save     Save a private report under $MOON_CLEAN_REPORT_DIR
  --redact   Hide the target path and file/directory names
EOF
}

while [ "$#" -gt 0 ]; do
  case "$1" in
    --top)
      [ "$#" -ge 2 ] || { echo "--top requires a value" >&2; exit 1; }
      TOP="$2"
      shift 2
      ;;
    --save) SAVE=1; shift ;;
    --redact) REDACT=1; shift ;;
    -h|--help) usage; exit 0 ;;
    -*) echo "unknown option: $1 (see --help)" >&2; exit 1 ;;
    *)
      [ -z "$TARGET" ] || { echo "only one directory may be provided" >&2; exit 1; }
      TARGET="$1"
      shift
      ;;
  esac
done

[ -n "$TARGET" ] || { usage >&2; exit 1; }
case "$TOP" in *[!0-9]*|'') echo "--top must be a positive integer" >&2; exit 1 ;; esac
[ "$TOP" -gt 0 ] || { echo "--top must be a positive integer" >&2; exit 1; }
[ -d "$TARGET" ] || { echo "directory not found: $TARGET" >&2; exit 1; }

TARGET="$(cd "$TARGET" && pwd -P)"
REPORT_DIR="${MOON_CLEAN_REPORT_DIR:-$HOME/.moon-clean/reports}"
TS="$(date +%Y%m%d-%H%M%S)"
NOW="$(date +%s)"
umask 077

TMP_DIR="$(mktemp -d "${TMPDIR:-/tmp}/moon-clean-folder.XXXXXX")"
trap 'rm -rf "$TMP_DIR"' EXIT
FILES="$TMP_DIR/files.tsv"
CHILDREN="$TMP_DIR/children.tsv"
EXTENSIONS="$TMP_DIR/extensions.txt"
FILE_LIST="$TMP_DIR/file-list.bin"
DIR_LIST="$TMP_DIR/dir-list.bin"
LINK_LIST="$TMP_DIR/link-list.bin"
CHILD_LIST="$TMP_DIR/child-list.bin"
SCAN_WARNINGS=0

collect_paths() {
  local output="$1"
  shift
  if ! find "$@" -print0 > "$output" 2>/dev/null; then
    SCAN_WARNINGS=$((SCAN_WARNINGS + 1))
  fi
}

collect_paths "$FILE_LIST" "$TARGET" -type f
collect_paths "$DIR_LIST" "$TARGET" -type d
collect_paths "$LINK_LIST" "$TARGET" -type l
collect_paths "$CHILD_LIST" "$TARGET" -mindepth 1 -maxdepth 1

safe_field() {
  printf '%s' "$1" | tr '\t\r\n' '   '
}

human_bytes() {
  awk -v b="$1" 'BEGIN {
    if (b >= 1099511627776) printf "%.1fT", b / 1099511627776;
    else if (b >= 1073741824) printf "%.1fG", b / 1073741824;
    else if (b >= 1048576) printf "%.1fM", b / 1048576;
    else if (b >= 1024) printf "%.1fK", b / 1024;
    else printf "%dB", b;
  }'
}

FILE_COUNT=0
RECENT_30=0
AGE_31_180=0
AGE_181_365=0
OLDER_365=0
while IFS= read -r -d '' file; do
  if bytes="$(stat -f '%z' "$file" 2>/dev/null)"; then
    size_status="measured"
  else
    bytes=0
    size_status="unreadable"
    SCAN_WARNINGS=$((SCAN_WARNINGS + 1))
  fi
  if ! mtime="$(stat -f '%m' "$file" 2>/dev/null)"; then mtime="$NOW"; SCAN_WARNINGS=$((SCAN_WARNINGS + 1)); fi
  age_days=$(((NOW - mtime) / 86400))
  FILE_COUNT=$((FILE_COUNT + 1))
  if [ "$age_days" -le 30 ]; then RECENT_30=$((RECENT_30 + 1));
  elif [ "$age_days" -le 180 ]; then AGE_31_180=$((AGE_31_180 + 1));
  elif [ "$age_days" -le 365 ]; then AGE_181_365=$((AGE_181_365 + 1));
  else OLDER_365=$((OLDER_365 + 1)); fi

  printf '%020d\t%s\t%s\n' "$bytes" "$size_status" "$(safe_field "$file")" >> "$FILES"
  base="$(basename "$file")"
  if [[ "$base" == *.* && "$base" != .* ]]; then
    ext="${base##*.}"
    printf '%s\n' "$(printf '%s' "$ext" | tr '[:upper:]' '[:lower:]')" >> "$EXTENSIONS"
  fi
done < "$FILE_LIST"

DIR_COUNT=0
SYMLINK_COUNT=0
while IFS= read -r -d '' item; do DIR_COUNT=$((DIR_COUNT + 1)); done < "$DIR_LIST"
while IFS= read -r -d '' item; do SYMLINK_COUNT=$((SYMLINK_COUNT + 1)); done < "$LINK_LIST"
[ "$DIR_COUNT" -eq 0 ] || DIR_COUNT=$((DIR_COUNT - 1))

while IFS= read -r -d '' child; do
  if du_output="$(du -sk "$child" 2>/dev/null)"; then
    kb="$(printf '%s\n' "$du_output" | awk 'NR==1 {print $1}')"
    kb="${kb:-0}"
    size_status="measured"
  else
    kb=0
    size_status="unreadable"
    SCAN_WARNINGS=$((SCAN_WARNINGS + 1))
  fi
  printf '%020d\t%s\t%s\n' "$((kb * 1024))" "$size_status" "$(safe_field "$child")" >> "$CHILDREN"
done < "$CHILD_LIST"

if du_output="$(du -sk "$TARGET" 2>/dev/null)"; then
  TOTAL_KB="$(printf '%s\n' "$du_output" | awk 'NR==1 {print $1}')"
  TOTAL_BYTES=$((${TOTAL_KB:-0} * 1024))
  TOTAL_SIZE="$(human_bytes "$TOTAL_BYTES")"
else
  TOTAL_BYTES=0
  TOTAL_SIZE="unknown"
  SCAN_WARNINGS=$((SCAN_WARNINGS + 1))
fi

report_ranked() {
  local file="$1" kind="$2" index=0 padded_bytes size_status path label shown_size
  [ -s "$file" ] || { echo "  none"; return; }
  while IFS=$'\t' read -r padded_bytes size_status path; do
    index=$((index + 1))
    if [ "$REDACT" -eq 1 ]; then label="$kind-$(printf '%02d' "$index")"; else label="$path"; fi
    if [ "$size_status" = "unreadable" ]; then shown_size="unknown"; else shown_size="$(human_bytes "$((10#$padded_bytes))")"; fi
    printf '  %8s  %s\n' "$shown_size" "$label"
  done < <(sort -nr "$file" | sed -n "1,${TOP}p")
}

report() {
  echo "Moon Clean Folder Report — read only ($(date '+%Y-%m-%d %H:%M'))"
  echo "Target: $([ "$REDACT" -eq 1 ] && printf '<redacted>' || printf '%s' "$TARGET")"
  echo "Privacy: $([ "$REDACT" -eq 1 ] && printf 'redacted structure' || printf 'local-only report; review before sharing')"
  echo "Total footprint: $TOTAL_SIZE"
  echo "Files: $FILE_COUNT | Direct and nested directories: $DIR_COUNT | Symlinks: $SYMLINK_COUNT"
  echo "Scan warnings: $SCAN_WARNINGS"
  echo "Note: footprint is not guaranteed reclaimable space; symlinks are not followed; no deletion performed."
  echo
  echo "## Largest direct children (top $TOP)"
  report_ranked "$CHILDREN" "item"
  echo
  echo "## Largest files (top $TOP)"
  report_ranked "$FILES" "file"
  echo
  echo "## File age distribution"
  echo "  0-30 days: $RECENT_30"
  echo "  31-180 days: $AGE_31_180"
  echo "  181-365 days: $AGE_181_365"
  echo "  Over 365 days: $OLDER_365"
  echo
  echo "## File extensions (top 10)"
  if [ -s "$EXTENSIONS" ]; then
    sort "$EXTENSIONS" | uniq -c | sort -nr | awk 'NR <= 10 {print "  " $0}'
  else
    echo "  none"
  fi
}

if [ "$SAVE" -eq 1 ]; then
  mkdir -p -m 700 "$REPORT_DIR"
  OUT="$REPORT_DIR/folder-$TS.txt"
  [ ! -e "$OUT" ] || OUT="$REPORT_DIR/folder-$TS-$$.txt"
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
