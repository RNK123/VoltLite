#!/usr/bin/env bash
set -euo pipefail
LOG="${XDG_DATA_HOME:-$HOME/.local/share}/VoltLite/diagnostics.log"
if [[ -f "$LOG" ]]; then
  tail -n 50 "$LOG"
else
  echo "Aucun log de diagnostic ($LOG)."
fi
