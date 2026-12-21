#!/bin/zsh
# Prepare the exact files for a GitHub Release. Publication is explicit.
set -euo pipefail
cd "$(dirname "$0")/.."
version=$(cat VERSION)
if [[ "${1:-}" == --publish ]]; then
  [[ -z "$(git status --porcelain)" ]] || { echo "Commit your release changes first."; exit 1; }
  [[ -f .signing/update.key ]] || { echo "Use the original signing checkout."; exit 1; }
  commit=$(git rev-parse HEAD)
  [[ "$(git ls-remote https://github.com/akhromets/pastefin.git refs/heads/main | cut -f1)" == "$commit" ]] ||
    { echo "Release from the pushed main commit."; exit 1; }
elif (( $# )); then
  echo "Usage: [PASTEFIN_PRIVATE=1] ./tools/release.sh [--publish]"
  exit 2
fi
./build.sh --release
channel=public
[[ "${PASTEFIN_PRIVATE:-0}" == 1 ]] && channel="private (GitHub CLI)"
echo "Update channel: $channel"
assets=("build/Pastefin-$version.dmg" "build/Pastefin-$version.zip" "build/Pastefin-$version.zip.sig")
(cd build && shasum -a 256 "Pastefin-$version.dmg" "Pastefin-$version.zip" "Pastefin-$version.zip.sig" > SHA256SUMS.txt)
assets+=(build/SHA256SUMS.txt)
if [[ "${1:-}" == --publish ]]; then
  gh release create "v$version" "${assets[@]}" --repo akhromets/pastefin --target "$commit" \
    --title "Pastefin $version" --generate-notes \
    --notes "Install with Pastefin-$version.dmg (Universal 2 for Apple silicon and Intel, macOS 14+, locally signed without Apple notarization). The ZIP and its signature are for in-app updates."
else
  ls -lh "${assets[@]}"
fi
