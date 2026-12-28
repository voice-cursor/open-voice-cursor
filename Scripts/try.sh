#!/bin/bash
# Build a trial copy without replacing the normal package or using a shell key.
set -euo pipefail
unset OPENAI_API_KEY
cd "$(dirname "$0")/.."

if (( $# )); then
  echo "Usage: Scripts/try.sh" >&2
  exit 2
fi
if [[ ! -f Sources/LiveBrain/LiveBrain.swift ]] || grep -q 'OVC_BRAIN' Sources/OpenVoiceCursorApp/*.swift; then
  echo "This checkout is too old to build the current Open Voice Cursor app. Update it, then run Scripts/try.sh again." >&2
  exit 1
fi

require_quit() {
  if pgrep -x OpenVoiceCursorApp >/dev/null; then
    echo "Open Voice Cursor is running. Choose Quit Open Voice Cursor in the menu bar, then run Scripts/try.sh again." >&2
    exit 1
  elif [[ $? != 1 ]]; then
    echo "Cannot check whether Open Voice Cursor is running. Stopping before launch." >&2
    exit 1
  fi
}

require_quit
out="$PWD/dist/try"
Scripts/package.sh --out "$out"
require_quit
echo "Starting Open Voice Cursor. Its window opens on Home; the key and permissions are in Settings."
open --env OPENAI_API_KEY= "$out/Open Voice Cursor.app"
