#!/bin/zsh
set -euo pipefail
cd "$(dirname "$0")/.."
./build.sh --sandbox
app="$PWD/build/PastefinLab.app"
log="$PWD/build/sandbox.log"
: > "$log"
fixture=$(uuidgen)
swift tools/pasteboard-fixture.swift write "$fixture"
open -n -W --stdout "$log" --stderr "$log.err" "$app" --args --sandbox-probe "$fixture"
swift tools/pasteboard-fixture.swift read "$fixture"
cat "$log"
grep -qx 'LAB PASS' "$log"
prefix="$HOME/Library/Containers/com.akhromets.Pastefin.SandboxLab/Data/tmp/fixture-$RANDOM"
CLIPSTACK_SNAPSHOT="$prefix" "$app/Contents/MacOS/Pastefin" > "$log.ui" 2> "$log.ui.err"
grep -q 'Open History' "$log.ui"
for name in General Privacy History shelf preview pinned search settings; do
  test -s "$prefix-$name.png"
done
echo "AppKit samples passed"
