#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT
export HOME="$(cd "$tmp" && pwd -P)"
cli="${1:-$PWD/moon-clean}"
mkdir -p "$HOME/data" "$HOME/.npm/_cacache"
printf 'sample' > "$HOME/data/name<script>alert(1).secret"
"$cli" version --latest 99.0.0 | grep -q '"outdated":true'
"$cli" folder "$HOME/data" --output "$HOME/report.html"
grep -q 'name\\u003cscript\\u003e' "$HOME/report.html"
if "$cli" folder "$HOME/data" --output "$HOME/report.html"; then exit 1; fi
ln -s "$HOME/report.html" "$HOME/alias.html"
"$cli" folder "$HOME/data" --output "$HOME/alias.html" --redact --force
grep -q 'secret' "$HOME/report.html"
if grep -q 'secret' "$HOME/alias.html"; then exit 1; fi
"$cli" tools --redact
test "$(stat -f %Lp "$HOME/.moon-clean/reports")" = 700
for file in "$HOME"/.moon-clean/reports/*; do test "$(stat -f %Lp "$file")" = 600; done
echo "Native report tests passed"
