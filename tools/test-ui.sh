#!/bin/zsh
# Draws every window with sample data and clicks through history, in dark and light.
# Uses a private pasteboard, a temporary history and default settings. Needs a logged-in desktop.
# Usage: ./tools/test-ui.sh [folder for the pictures]
set -euo pipefail
cd "$(dirname "$0")/.."
out="${1:-build/ui}"
mkdir -p "$out"
swift build
for look in dark light; do
  args=()
  [[ $look == light ]] && args=(--light)
  CLIPSTACK_SNAPSHOT="$out/$look" .build/debug/Pastefin "${args[@]}" > "$out/$look.log"
  grep -qx 'History interactions passed' "$out/$look.log"
  for name in preview pinned search multiple shelf update settings General History Privacy; do
    test -s "$out/$look-$name.png"
  done
done
echo "Interface checks passed. Pictures are in $out"
