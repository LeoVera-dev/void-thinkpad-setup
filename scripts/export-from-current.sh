#!/usr/bin/env bash
set -euo pipefail
# Run this on the SOURCE machine to refresh package lists / notes.
OUT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)"
xbps-query -m | sort > "$OUT_DIR/pkg/manual-packages.current.txt"
xbps-query -l | awk '{print $2}' | sort > "$OUT_DIR/pkg/all-packages.current.txt"
ls -1 /var/service | sort > "$OUT_DIR/pkg/enabled-services.current.txt"
echo "Exported package/service lists into $OUT_DIR/pkg/"
