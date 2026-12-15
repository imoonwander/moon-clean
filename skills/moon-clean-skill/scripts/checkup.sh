#!/usr/bin/env bash
# moon-clean checkup — read-only disk usage report. Never deletes anything.
#
# Usage:
#   checkup.sh [--save] [--no-scan] [--redact]
#
#   --save     also write the report to $MOON_CLEAN_REPORT_DIR
#              (default: ~/.moon-clean/reports/checkup-<timestamp>.txt)
#   --no-scan  skip the slow "largest directories under $HOME" scan
#   --redact   hide filenames and user-defined directory names; implies --no-scan
#
# This script only measures. Classification labels are hints for the
# agent/human who reads the report; deletion decisions stay with them.

set -uo pipefail

SAVE=0
SCAN=1
REDACT=0

usage() {
  sed -n '2,14p' "$0"
}

for arg in "$@"; do
  case "$arg" in
    --save) SAVE=1 ;;
    --no-scan) SCAN=0 ;;
    --redact) REDACT=1; SCAN=0 ;;
    -h|--help) usage; exit 0 ;;
    *) echo "unknown option: $arg (see --help)" >&2; exit 1 ;;
  esac
done

REPORT_DIR="${MOON_CLEAN_REPORT_DIR:-$HOME/.moon-clean/reports}"
TS="$(date +%Y%m%d-%H%M%S)"

# Reports can contain local paths and filenames. Keep saved copies private even
# when the caller has a permissive umask.
umask 077

size_of() { du -xsh "$1" 2>/dev/null | cut -f1; }

row() { # row <label> <path-or-size> <class>
  printf '  %-34s %10s   %s\n' "$1" "${2:--}" "$3"
}

display_path() {
  if [ "$REDACT" -eq 1 ] && [ "${1#"$HOME"}" != "$1" ]; then
    printf '~%s' "${1#"$HOME"}"
  else
    printf '%s' "$1"
  fi
}

report() {
  echo "Moon Clean Report — checkup only ($(date '+%Y-%m-%d %H:%M'))"
  echo "Mode: report first, delete only after confirmation"
  if [ "$REDACT" -eq 1 ]; then
    echo "Privacy: redacted summary; filenames and custom directory names omitted"
  else
    echo "Privacy: local-only report; review and redact before sharing"
  fi
  echo

  echo "## Disk"
  # macOS: / is the sealed system volume; user data lives on /System/Volumes/Data
  DATA_VOL="/System/Volumes/Data"; [ -d "$DATA_VOL" ] || DATA_VOL="/"
  df -h "$DATA_VOL" | awk 'NR==2 {printf "  used %s of %s (%s), %s free\n", $3, $2, $5, $4}'
  echo

  echo "## User-level (label: category · suggested handling)"
  echo "  Sizes are current footprints, not guaranteed reclaimable bytes."
  row "~/Library/Caches"        "$(size_of "$HOME/Library/Caches")"        "drill into large apps, no bulk delete"
  row "~/Library/Logs"          "$(size_of "$HOME/Library/Logs")"          "review files >90d (size shown: all logs)"
  row "~/Downloads"             "$(size_of "$HOME/Downloads")"             "human confirm only"
  row "iOS backups"             "$(size_of "$HOME/Library/Application Support/MobileSync/Backup")" "human confirm only"
  echo

  echo "## Developer caches"
  row "Xcode DerivedData"       "$(size_of "$HOME/Library/Developer/Xcode/DerivedData")" "review by tool"
  row "CoreSimulator"           "$(size_of "$HOME/Library/Developer/CoreSimulator")"     "review by tool"
  row "npm cache"               "$(size_of "$HOME/.npm/_cacache")"                  "review by tool"
  row "pnpm store"              "$(size_of "$HOME/Library/pnpm/store" || true)"  "review by tool"
  row "pip cache"               "$(size_of "$HOME/Library/Caches/pip")"    "review by tool"
  row "generic ~/.cache"        "$(size_of "$HOME/.cache")"                "review by tool"
  echo "## Downloads — largest files (top 10, report only)"
  if [ "$REDACT" -eq 1 ]; then
    echo "  hidden by --redact (rerun locally without --redact to inspect filenames)"
  else
    find "$HOME/Downloads" -type f -size +100M -exec du -h {} + 2>/dev/null | sort -rh | head -10 | sed 's/^/  /'
  fi
  echo

  if [ "$SCAN" -eq 1 ]; then
    echo "## Largest directories under \$HOME (depth 2, top 15 — may take a while)"
    du -xh -d 2 "$HOME" 2>/dev/null | sort -rh | head -15 | sed 's/^/  /'
    echo
  fi

  echo "## Agent skills directories"
  for d in "$HOME/.claude/skills" "$HOME/.codex/skills"; do
    [ -d "$d" ] || continue
    echo "  $(display_path "$d"): $(ls "$d" 2>/dev/null | wc -l | tr -d ' ') entries, $(size_of "$d")"
  done
  echo

  echo "Deletion exclusions: Documents, Desktop, Pictures, source code, .git, browser data."
  echo "Note: the optional size scan is read-only and may list directory names under \$HOME."
  echo "No deletion performed. Pick candidates from 'review by tool' first."
}

if [ "$SAVE" -eq 1 ]; then
  mkdir -p -m 700 "$REPORT_DIR"
  OUT="$REPORT_DIR/checkup-$TS.txt"
  if [ -e "$OUT" ]; then
    OUT="$REPORT_DIR/checkup-$TS-$$.txt"
  fi
  if ! report | tee "$OUT"; then
    echo "failed to save report: $OUT" >&2
    exit 1
  fi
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
