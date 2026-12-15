#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."
if [ -z "${DEVELOPER_DIR:-}" ] && [ -d "/Applications/Xcode.app/Contents/Developer" ]; then
    export DEVELOPER_DIR="/Applications/Xcode.app/Contents/Developer"
fi
configuration="${1:-release}"
if [ "$#" -gt 1 ]; then
    echo 'Moon Clean has one build. Usage: build-app.sh [release|debug]' >&2
    exit 2
fi
case "$configuration" in
    release|debug) ;;
    *) echo 'Usage: build-app.sh [release|debug]' >&2; exit 2 ;;
esac
app_name="Moon Clean"
bundle_id="net.moontool.MoonClean"
icon=assets/icon/MoonClean.icns
swift build -c "$configuration"
bin_dir="$(swift build -c "$configuration" --show-bin-path)"
app_dir="$PWD/dist/$app_name.app"
rm -rf "$app_dir"
mkdir -p "$app_dir/Contents/MacOS" "$app_dir/Contents/Resources"
cp "$bin_dir/MoonClean" "$app_dir/Contents/MacOS/MoonClean"
cp "$icon" "$app_dir/Contents/Resources/MoonClean.icns"
cat > "$app_dir/Contents/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>CFBundleExecutable</key><string>MoonClean</string>
<key>CFBundleIdentifier</key><string>net.moontool.MoonClean</string>
<key>CFBundleName</key><string>Moon Clean</string>
<key>CFBundleDisplayName</key><string>Moon Clean</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>CFBundleIconFile</key><string>MoonClean</string>
<key>CFBundleShortVersionString</key><string>0.1.0</string>
<key>CFBundleVersion</key><string>32</string>
<key>LSMinimumSystemVersion</key><string>14.0</string>
<key>NSHighResolutionCapable</key><true/>
</dict></plist>
PLIST
/usr/libexec/PlistBuddy -c "Set :CFBundleIdentifier $bundle_id" "$app_dir/Contents/Info.plist"
/usr/libexec/PlistBuddy -c "Set :CFBundleName $app_name" "$app_dir/Contents/Info.plist"
/usr/libexec/PlistBuddy -c "Set :CFBundleDisplayName $app_name" "$app_dir/Contents/Info.plist"
/usr/libexec/PlistBuddy -c "Set :CFBundleShortVersionString $(cat VERSION)" "$app_dir/Contents/Info.plist"
skill="$app_dir/Contents/Resources/moon-clean-skill"
bash scripts/package-skill.sh "$skill" "$bin_dir/MoonCleanReport"
codesign --force --sign - "$app_dir"
echo "Built: $app_dir"
echo "Local ad-hoc signature only. Open the app in dist or install it manually."
