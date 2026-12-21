#!/bin/zsh
# Point the README and website downloads at the version in VERSION. Run after publishing it.
set -euo pipefail
cd "$(dirname "$0")/.."
new=$(cat VERSION)
old=$(grep -oE 'releases/tag/v[0-9]+[.][0-9]+[.][0-9]+' README.md | head -1 | sed 's/.*v//')
[[ -n "$old" ]] || { echo "No release link in README.md"; exit 1; }
if [[ "$old" == "$new" ]]; then echo "Links already point at $new"; exit 0; fi
sed -i '' "s/${old//./[.]}/$new/g" README.md site/index.html
echo "Links now point at $new. Commit README.md and site/index.html to publish them."
