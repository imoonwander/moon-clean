#!/usr/bin/env bash
# Unified read-only entry point for targeted Moon Clean analysis.

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"

usage() {
  cat <<'EOF'
Usage:
  analyze.sh applications [applications-dir] [--save] [--redact]
  analyze.sh app <path-to-app> [--save] [--redact]
  analyze.sh folder <directory> [--top N] [--save] [--redact]

All modes are read-only. They report candidates and never delete files.
EOF
}

[ "$#" -gt 0 ] || { usage >&2; exit 1; }
MODE="$1"
shift

case "$MODE" in
  applications) exec "$SCRIPT_DIR/analyze-applications.sh" "$@" ;;
  app) exec "$SCRIPT_DIR/analyze-app.sh" "$@" ;;
  folder) exec "$SCRIPT_DIR/analyze-folder.sh" "$@" ;;
  -h|--help) usage ;;
  *) echo "unknown analysis mode: $MODE" >&2; usage >&2; exit 1 ;;
esac
