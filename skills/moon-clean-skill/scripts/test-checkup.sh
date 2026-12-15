#!/usr/bin/env bash

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
CHECKUP="$SCRIPT_DIR/checkup.sh"
TMP="$(mktemp -d "${TMPDIR:-/tmp}/moon-clean-test.XXXXXX")"
trap 'rm -rf "$TMP"' EXIT

HOME_DIR="$TMP/home"
REPORT_DIR="$TMP/reports"
mkdir -p "$HOME_DIR/Downloads" "$HOME_DIR/Library/Caches" "$HOME_DIR/Library/Logs" \
  "$HOME_DIR/.claude/skills/example-skill"

PATH="/usr/bin:/bin" "$CHECKUP" --help | grep -q -- '--redact'

if PATH="/usr/bin:/bin" "$CHECKUP" --unknown >"$TMP/unknown.out" 2>"$TMP/unknown.err"; then
  echo "expected an unknown option to fail" >&2
  exit 1
fi
grep -q 'unknown option' "$TMP/unknown.err"

HOME="$HOME_DIR" MOON_CLEAN_REPORT_DIR="$REPORT_DIR" PATH="/usr/bin:/bin" \
  "$CHECKUP" --save --redact >"$TMP/run.out"

grep -q 'Report saved privately.' "$TMP/run.out"
if grep -q "$TMP" "$TMP/run.out"; then
  echo "redacted stdout leaked a temporary path" >&2
  exit 1
fi

REPORT="$(find "$REPORT_DIR" -type f -name 'checkup-*.txt' -print -quit)"
[ -n "$REPORT" ]
grep -q 'Privacy: redacted summary' "$REPORT"
grep -q 'hidden by --redact' "$REPORT"
grep -q '~/.claude/skills' "$REPORT"
if grep -q "$HOME_DIR" "$REPORT"; then
  echo "redacted report leaked the temporary HOME path" >&2
  exit 1
fi

if stat -f '%Lp' "$REPORT" >/dev/null 2>&1; then
  MODE="$(stat -f '%Lp' "$REPORT")"
else
  MODE="$(stat -c '%a' "$REPORT")"
fi
[ "$MODE" = "600" ]

if stat -f '%Lp' "$REPORT_DIR" >/dev/null 2>&1; then
  DIR_MODE="$(stat -f '%Lp' "$REPORT_DIR")"
else
  DIR_MODE="$(stat -c '%a' "$REPORT_DIR")"
fi
[ "$DIR_MODE" = "700" ]

echo "checkup tests passed"
