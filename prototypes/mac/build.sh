#!/bin/zsh
set -eu
cd "$(dirname "$0")/../.."
app="$PWD/build/Pastefin Lab.app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources" build/lab
swiftc -swift-version 5 -target "$(uname -m)-apple-macos14.0" prototypes/mac/*.swift -o "$app/Contents/MacOS/PastefinLab"
if [[ ! -e build/AppIcon.icns ]]; then
  swift tools/make-icon.swift build/lab/Lab.iconset
  iconutil -c icns build/lab/Lab.iconset -o build/lab/Lab.icns
  cp build/lab/Lab.icns "$app/Contents/Resources/Lab.icns"
else
  cp build/AppIcon.icns "$app/Contents/Resources/Lab.icns"
fi
cat > "$app/Contents/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<plist version="1.0"><dict>
<key>CFBundleIdentifier</key><string>dev.local.pastefin.designlab</string>
<key>CFBundleName</key><string>Pastefin Lab</string>
<key>CFBundleExecutable</key><string>PastefinLab</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>CFBundleIconFile</key><string>Lab</string>
<key>CFBundleVersion</key><string>1</string>
<key>LSMinimumSystemVersion</key><string>14.0</string>
</dict></plist>
PLIST
codesign --force --sign - "$app"
"$app/Contents/MacOS/PastefinLab" --test
if [[ "${1:-}" == --snapshot ]]; then
  "$app/Contents/MacOS/PastefinLab" --snapshot
fi
