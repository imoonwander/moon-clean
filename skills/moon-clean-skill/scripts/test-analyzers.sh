#!/usr/bin/env bash

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
TMP="$(mktemp -d "${TMPDIR:-/tmp}/moon-clean-analyzers-test.XXXXXX")"
cleanup() {
  chmod -R u+rwx "$TMP" 2>/dev/null || true
  rm -rf "$TMP"
}
trap cleanup EXIT

HOME_DIR="$TMP/home"
REPORT_DIR="$TMP/reports"
APPS="$TMP/Applications"
FOLDER="$TMP/folder"
mkdir -p "$HOME_DIR" "$APPS/Alpha.app/Contents" "$APPS/Beta.app/Contents" "$FOLDER/sub"
printf 'alpha' > "$APPS/Alpha.app/Contents/data.bin"
printf 'beta-data' > "$APPS/Beta.app/Contents/data.bin"
printf 'small' > "$FOLDER/alpha.txt"
printf 'larger-content' > "$FOLDER/sub/beta.log"

cat > "$APPS/Alpha.app/Contents/Info.plist" <<'EOF'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
  <key>CFBundleIdentifier</key><string>dev.moon.alpha</string>
  <key>CFBundleShortVersionString</key><string>1.2.3</string>
  <key>CFBundleExecutable</key><string>Alpha</string>
</dict></plist>
EOF
mkdir -p "$HOME_DIR/Library/Caches/dev.moon.alpha"
mkdir -p "$HOME_DIR/Library/Containers/dev.moon.alpha"
mkdir -p "$HOME_DIR/Library/Application Support/Alpha"
printf 'cache' > "$HOME_DIR/Library/Caches/dev.moon.alpha/cache.bin"
printf 'data' > "$HOME_DIR/Library/Containers/dev.moon.alpha/data.bin"
printf 'support' > "$HOME_DIR/Library/Application Support/Alpha/settings.bin"

mkdir -p "$APPS/Unreadable.app/Contents"
chmod 000 "$APPS/Unreadable.app/Contents"

HOME="$HOME_DIR" MOON_CLEAN_REPORT_DIR="$REPORT_DIR" \
  "$SCRIPT_DIR/analyze-applications.sh" "$APPS" --save --redact > "$TMP/apps.out"
grep -q 'Apps: 3' "$TMP/apps.out"
grep -q 'Unreadable app bundles: 1' "$TMP/apps.out"
grep -q 'app-001' "$TMP/apps.out"
if grep -q 'Alpha\|Beta\|moon-clean-analyzers-test' "$TMP/apps.out"; then
  echo "redacted applications report leaked a name or path" >&2
  exit 1
fi

"$SCRIPT_DIR/analyze-applications.sh" "$APPS" > "$TMP/apps-local.out"
grep -q 'unknown' "$TMP/apps-local.out"
if grep -q 'File Doesn.t Exist\|Will Create' "$TMP/apps-local.out"; then
  echo "applications report exposed a PlistBuddy missing-file message" >&2
  exit 1
fi

"$SCRIPT_DIR/analyze-folder.sh" "$FOLDER" --top 5 > "$TMP/folder.out"
grep -q 'Files: 2' "$TMP/folder.out"
grep -q 'alpha.txt' "$TMP/folder.out"
grep -q 'txt' "$TMP/folder.out"

"$SCRIPT_DIR/analyze-folder.sh" "$FOLDER" --top 5 --redact > "$TMP/folder-redacted.out"
grep -q 'file-01' "$TMP/folder-redacted.out"
if grep -q 'alpha.txt\|beta.log\|moon-clean-analyzers-test' "$TMP/folder-redacted.out"; then
  echo "redacted folder report leaked a name or path" >&2
  exit 1
fi

HOME="$HOME_DIR" "$SCRIPT_DIR/analyze-app.sh" "$APPS/Alpha.app" > "$TMP/app.out"
grep -q 'Application: Alpha' "$TMP/app.out"
grep -q 'Bundle ID: dev.moon.alpha' "$TMP/app.out"
grep -q 'Version: 1.2.3' "$TMP/app.out"
grep -q 'rebuildable.*Library/Caches/dev.moon.alpha' "$TMP/app.out"
grep -q 'user-data.*Library/Containers/dev.moon.alpha' "$TMP/app.out"
grep -q 'user-data.*Library/Application Support/Alpha' "$TMP/app.out"

HOME="$HOME_DIR" "$SCRIPT_DIR/analyze.sh" app "$APPS/Alpha.app" --redact > "$TMP/app-redacted.out"
grep -q 'Application: <redacted-app>' "$TMP/app-redacted.out"
grep -q 'candidate-01' "$TMP/app-redacted.out"
if grep -q 'Alpha\|dev.moon.alpha\|moon-clean-analyzers-test' "$TMP/app-redacted.out"; then
  echo "redacted single-app report leaked an app identity or path" >&2
  exit 1
fi

HOME="$HOME_DIR" MOON_CLEAN_REPORT_DIR="$REPORT_DIR" \
  "$SCRIPT_DIR/analyze-app.sh" "$APPS/Alpha.app" --save --redact > "$TMP/app-saved.out"
APP_REPORT="$(find "$REPORT_DIR" -type f -name 'app-*.txt' -print -quit)"
[ -n "$APP_REPORT" ]
[ "$(stat -f '%Lp' "$APP_REPORT")" = "600" ]

if "$SCRIPT_DIR/analyze-app.sh" "$FOLDER" > "$TMP/not-app.out" 2>&1; then
  echo "single-app analyzer accepted a non-.app directory" >&2
  exit 1
fi

"$SCRIPT_DIR/analyze.sh" folder "$FOLDER" --top 1 > "$TMP/unified-folder.out"
grep -q 'Moon Clean Folder Report' "$TMP/unified-folder.out"

"$SCRIPT_DIR/analyze.sh" applications "$APPS" --redact > "$TMP/unified-applications.out"
grep -q 'Moon Clean Applications Report' "$TMP/unified-applications.out"

REPORT="$(find "$REPORT_DIR" -type f -name 'applications-*.txt' -print -quit)"
[ -n "$REPORT" ]
MODE="$(stat -f '%Lp' "$REPORT")"
[ "$MODE" = "600" ]

echo "analyzer tests passed"
