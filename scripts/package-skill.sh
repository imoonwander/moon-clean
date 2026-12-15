#!/usr/bin/env bash
# Copy only the runtime files. Materialize VERSION for installs outside the checkout.
set -euo pipefail
cd "$(dirname "$0")/.."
destination="${1:-dist/moon-clean-skill}"
if [[ -e "$destination" || -L "$destination" ]]; then
    echo "Choose a new output directory: $destination" >&2
    exit 1
fi
binary="${2:-}"
if [[ -z "$binary" ]]; then
    swift build -c release --product MoonCleanReport
    binary="$(swift build -c release --show-bin-path)/MoonCleanReport"
fi
mkdir -p "$destination/scripts"
cp "$binary" "$destination/scripts/MoonCleanReport"
codesign --force --sign - "$destination/scripts/MoonCleanReport"
cp -R skills/moon-clean-skill/{assets,agents} "$destination/"
cp VERSION LICENSE skills/moon-clean-skill/SKILL.md "$destination/"
cp skills/moon-clean-skill/scripts/{analyze*.sh,checkup.sh,moon-clean} "$destination/scripts/"
