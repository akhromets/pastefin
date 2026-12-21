#!/bin/zsh
# Run from the checkout after signing Pastefin.app.
set -euo pipefail
version=$(cat VERSION)
image="build/Pastefin-$version.dmg"
work=$(mktemp -d "$PWD/build/dmg.XXXXXXXX")
mounted=0
cleanup() {
  if (( mounted )); then
    hdiutil detach "$work/volume" -quiet || return 1
  fi
  rm -rf "$work"
}
trap cleanup EXIT
mkdir "$work/source" "$work/volume"
ditto build/Pastefin.app "$work/source/Pastefin.app"
ln -s /Applications "$work/source/Applications"
hdiutil create -quiet -volname "Pastefin $version" -fs HFS+ -format UDZO \
  -srcfolder "$work/source" "$work/installer.dmg"
hdiutil verify -quiet "$work/installer.dmg"
hdiutil attach -quiet -readonly -nobrowse -mountpoint "$work/volume" "$work/installer.dmg"
mounted=1
[[ "$(readlink "$work/volume/Applications")" == /Applications ]]
codesign --verify --strict --deep "$work/volume/Pastefin.app"
diff -qr build/Pastefin.app "$work/volume/Pastefin.app"
hdiutil detach -quiet "$work/volume"
mounted=0
mv -f "$work/installer.dmg" "$image"
echo "Verified $image"
