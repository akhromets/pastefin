#!/bin/zsh
# Builds Pastefin.app into ./build. Usage: ./build.sh [--install|--release|--public|--store|--sandbox]
#   --install  copies the app to ~/Applications and launches it.
#   --release  universal, signed public-channel release (PASTEFIN_PRIVATE=1 for the GitHub CLI channel).
set -euo pipefail
cd "$(dirname "$0")"

APP=build/Pastefin.app
BUNDLE_ID=dev.local.clipstack

VERSION=$(cat VERSION)
[[ "$VERSION" =~ '^[0-9]+[.][0-9]+[.][0-9]+$' ]] || exit 1
if [[ "${1:-}" == "--store" ]]; then
  APP=build/store/Pastefin.app
  BUNDLE_ID=com.akhromets.Pastefin.StorePreview
  UPDATE_KEY=""
  flags=(-c release --scratch-path build/store-work -Xswiftc -DSTORE)
elif [[ "${1:-}" == "--sandbox" ]]; then
  APP=build/PastefinLab.app
  BUNDLE_ID=com.akhromets.Pastefin.SandboxLab
  UPDATE_KEY=""
  flags=(-c debug --scratch-path build/lab -Xswiftc -DSTORE -Xswiftc -DSANDBOX_PROBE)
elif [[ "${1:-}" == "--public" ]]; then
  APP=build/public/Pastefin.app
  UPDATE_KEY=$(cat tools/update-public-key.txt)
  flags=(-c release --scratch-path build/public-work -Xswiftc -DPUBLIC_RELEASE)
else
  mkdir -p .signing
  chmod 700 .signing
  flags=(-c release)
  if [[ "${1:-}" == "--release" ]]; then
    flags+=(--arch arm64 --arch x86_64)
    # Releases use the public update channel unless you opt into the private GitHub CLI one.
    if [[ "${PASTEFIN_PRIVATE:-0}" != 1 ]]; then
      [[ -f .signing/update.key ]] || { echo "Missing release key. Use the original signing checkout."; exit 1; }
      flags+=(-Xswiftc -DPUBLIC_RELEASE)
    fi
  fi
  UPDATE_KEY=$(umask 077; swift tools/sign-update.swift)
  # Every release must be signed with the key installed copies trust, whatever the channel.
  if [[ "${1:-}" == "--release" && "$UPDATE_KEY" != "$(cat tools/update-public-key.txt)" ]]; then
    echo "Release key mismatch: this checkout's .signing/update.key is not the published one"; exit 1
  fi
fi
swift build "${flags[@]}"
binary="$(swift build "${flags[@]}" --show-bin-path)/Pastefin"
if [[ "${1:-}" == "--release" ]]; then
  lipo "$binary" -verify_arch arm64
  lipo "$binary" -verify_arch x86_64
fi
"$binary" --selftest

rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$binary" "$APP/Contents/MacOS/Pastefin"

if [[ ! -f build/AppIcon.icns || tools/make-icon.swift -nt build/AppIcon.icns ]]; then
  rm -rf build/AppIcon.iconset
  swiftc -O tools/make-icon.swift -o build/make-icon
  build/make-icon build/AppIcon.iconset
  iconutil -c icns build/AppIcon.iconset -o build/AppIcon.icns
fi
cp build/AppIcon.icns "$APP/Contents/Resources/AppIcon.icns"
cp PRIVACY.md "$APP/Contents/Resources/PRIVACY.md"

cat > "$APP/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleIdentifier</key><string>$BUNDLE_ID</string>
  <key>CFBundleName</key><string>Pastefin</string>
  <key>CFBundleDisplayName</key><string>Pastefin</string>
  <key>CFBundleExecutable</key><string>Pastefin</string>
  <key>CFBundleIconFile</key><string>AppIcon</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleShortVersionString</key><string>$VERSION</string>
  <key>ClipstackUpdateKey</key><string>$UPDATE_KEY</string>
  <key>CFBundleVersion</key><string>$VERSION</string>
  <key>CFBundleDevelopmentRegion</key><string>en</string>
  <key>LSMinimumSystemVersion</key><string>14.0</string>
  <key>LSUIElement</key><true/>
  <key>NSHighResolutionCapable</key><true/>
</dict>
</plist>
PLIST

if [[ "${1:-}" == "--sandbox" || "${1:-}" == "--store" ]]; then
  codesign --force --options runtime --sign - --entitlements tools/Sandbox.entitlements "$APP"
  codesign --verify --strict --deep "$APP"
  echo "Built $APP"
  exit 0
fi
if [[ "${1:-}" == "--public" ]]; then
  codesign --force --options runtime --sign - "$APP"
  codesign --verify --strict --deep "$APP"
  echo "Built $APP for local testing only"
  exit 0
fi

# Stable local signature: a self-signed certificate kept in its own keychain in .signing/
# (your login keychain is not touched). The app's identity then stays the same across rebuilds,
# so the Accessibility permission survives updates. Falls back to ad-hoc if anything fails.
SIGN_DIR="$PWD/.signing"
KC="$SIGN_DIR/clipstack.keychain-db"
KC_PASS_FILE="$SIGN_DIR/local-password"
if [[ ! -f "$KC" && ! -f "$KC_PASS_FILE" ]]; then
  (umask 077; openssl rand -hex 32 > "$KC_PASS_FILE")
fi
if [[ ! -s "$KC_PASS_FILE" ]]; then
  echo "Existing signing keychain needs migration. See docs/RELEASING.md."
  exit 1
fi
KC_PW=$(cat "$KC_PASS_FILE")
CERT_NAME="Clipstack Local Signing"

make_identity() {
  mkdir -p "$SIGN_DIR" && chmod 700 "$SIGN_DIR"
  cat > "$SIGN_DIR/cert.cnf" <<CNF
[req]
distinguished_name=dn
x509_extensions=ext
prompt=no
[dn]
CN=$CERT_NAME
[ext]
basicConstraints=critical,CA:false
keyUsage=critical,digitalSignature
extendedKeyUsage=critical,codeSigning
CNF
  openssl req -x509 -newkey rsa:2048 -nodes -days 3650 -config "$SIGN_DIR/cert.cnf" \
    -keyout "$SIGN_DIR/key.pem" -out "$SIGN_DIR/cert.pem" 2>/dev/null
  local legacy=()
  openssl pkcs12 -help 2>&1 | grep -q -- '-legacy' && legacy=(-legacy)
  openssl pkcs12 -export "${legacy[@]}" -inkey "$SIGN_DIR/key.pem" -in "$SIGN_DIR/cert.pem" \
    -out "$SIGN_DIR/id.p12" -passout "pass:$KC_PW" -name "$CERT_NAME"
  security create-keychain -p "$KC_PW" "$KC"
  security set-keychain-settings -lut 300 "$KC"
  security unlock-keychain -p "$KC_PW" "$KC"
  security import "$SIGN_DIR/id.p12" -k "$KC" -P "$KC_PW" -T /usr/bin/codesign >/dev/null
  security set-key-partition-list -S apple-tool:,apple: -s -k "$KC_PW" "$KC" >/dev/null 2>&1
  rm -f "$SIGN_DIR/key.pem" "$SIGN_DIR/id.p12"
}

sign_stable() {
  local orig=("${(@f)$(security list-keychains -d user | sed -e 's/^ *"//' -e 's/"$//')}")
  (( ${#orig} )) || return 1
  {
    [[ -f "$KC" ]] || make_identity || return 1
    security unlock-keychain -p "$KC_PW" "$KC" || return 1
    # Lock after 5 minutes and on sleep, also for keychains made by older versions.
    security set-keychain-settings -lut 300 "$KC"
    local hash
    hash=$(security find-identity -p codesigning "$KC" | awk -v n="\"$CERT_NAME\"" '$0 ~ n {print $2; exit}')
    [[ -n "$hash" ]] || return 1
    # codesign only finds identities in the search list: add our keychain for this one call, then restore.
    security list-keychains -d user -s "${orig[@]}" "$KC"
    # Hardened runtime: no injected libraries, so nothing can borrow this signature
    # to read the history key from the Keychain.
    codesign --force --options runtime --sign "$hash" --identifier "$BUNDLE_ID" "$APP"
  } always {
    security list-keychains -d user -s "${orig[@]}"
    # Don't leave the signing key usable after the build.
    [[ -f "$KC" ]] && security lock-keychain "$KC"
  }
}

if sign_stable; then
  echo "Signed with the stable local certificate"
elif [[ "${1:-}" == "--release" ]]; then
  echo "Stable signing failed. Refusing to publish an ad-hoc build."
  exit 1
else
  echo "Stable signing failed, using ad-hoc (Accessibility may need re-enabling after updates)"
  codesign --force --options runtime --sign - --identifier "$BUNDLE_ID" "$APP"
fi
echo "Built $APP"

if [[ "${1:-}" == "--release" ]]; then
  archive="build/Pastefin-$VERSION.zip"
  codesign --verify --strict --deep "$APP"
  ditto -c -k --keepParent --norsrc "$APP" "$archive"
  swift tools/sign-update.swift "$archive"
  "$APP/Contents/MacOS/Pastefin" --verify-update "$archive"
  ./tools/make-dmg.sh
  echo "Prepared $archive and $archive.sig"
fi

if [[ "${1:-}" == "--install" ]]; then
  mkdir -p ~/Applications
  if pgrep -x Pastefin >/dev/null || pgrep -x Clipstack >/dev/null; then
    echo "Quit Pastefin from its menu before reinstalling."
    exit 1
  fi
  if [[ -d ~/Applications/Clipstack.app && ! -d ~/Applications/Pastefin.app ]]; then
    echo "Move the old Clipstack.app out of Applications before installing Pastefin."
    exit 1
  fi
  rm -rf ~/Applications/Pastefin.app
  cp -R "$APP" ~/Applications/
  open ~/Applications/Pastefin.app
  echo "Installed to ~/Applications/Pastefin.app and launched"
fi
