# Release channels

The default release command retains the private GitHub CLI updater. For public-channel packaging use `PASTEFIN_PUBLIC=1 ./tools/release.sh` with the original signing checkout. The release public key must match `tools/update-public-key.txt`. The public client uses the first 100 GitHub releases, excluding drafts and prereleases. Check [publication readiness](OPEN_SOURCE.md) before publishing. The Store preview and sandbox lab have separate identities and never use this updater.

New signing checkouts generate a random password in `.signing/local-password`. For an older keychain, supply its current password in that file with mode 0600 and no extra lines. Rotate the old shared password in Keychain Access and update the file together. Never remove an existing keychain as a migration shortcut.

## Private updates

Pastefin uses stable GitHub Releases in `akhromets/pastefin`. A commit or tag alone does not trigger an update. Checks look at the most recent 100 published stable releases and select the highest newer `vMAJOR.MINOR.PATCH` tag.

The app and assets use the Pastefin name starting with 1.3. The code-signing identity, bundle ID, Keychain service and history path remain stable. The old updater expects Clipstack asset names, so the first upgrade across the rename is manual.

## Before building

Use the original signing checkout. Back up `.signing/` securely. Its local certificate gives macOS a consistent app identity. Its independent Ed25519 key, `update.key`, signs the ZIP. Losing the key requires a manual reinstall to trust a new key. Never upload that directory or copy private keys to client Macs.

This workflow targets the owner’s Mac. Release builds include arm64 and x86_64 and use the original local certificate. Regular development builds target the host. Wider distribution needs a separate signing and notarization plan.

## Prepare locally

1. Increment `VERSION` (for example, `1.3.2`). Keep all three components numeric with no leading zeros.
2. Run `./tools/release.sh`. It runs self-tests, signs the bundle, creates and verifies the update ZIP and signature, then mounts the DMG read-only and compares its app with the original. The DMG is for manual installation. No files are published in this step.
3. Confirm that the installed app and the build trust the same public key. Run this for each bundle and compare the output.

```sh
plutil -extract ClipstackUpdateKey raw ~/Applications/Pastefin.app/Contents/Info.plist
plutil -extract ClipstackUpdateKey raw build/Pastefin.app/Contents/Info.plist
```

## Publish when ready

Commit and push the reviewed source, then run from that same clean commit with an authorized GitHub CLI account.

```sh
./tools/release.sh --publish
```

This checks for a clean checkout at the pushed main commit, rebuilds and attaches the DMG, ZIP, ZIP signature and SHA256SUMS.txt to a new GitHub Release. Creating a tag by itself does not run the local signing script.

On the previous installed version, check for updates and approve the restart. Verify the new version, pins, recording pause and auto-paste. If launch fails, quit Pastefin and reinstall a compatible source version using the original signing directory. Once history is encrypted, use version 1.2.0 or later. A bundle exchange is atomic, but there is no automatic rollback after a launch failure.

## Homebrew tap

After publishing a stable tag, update `Formula/pastefin.rb` in [akhromets/homebrew-tap](https://github.com/akhromets/homebrew-tap). Verify the tag points to the release commit. Download its GitHub source tarball, calculate `shasum -a 256` on that archive and update the URL and SHA-256 together. Check the build script still supports the public channel and Homebrew’s build sandbox. Verify a fresh install and `brew test akhromets/tap/pastefin` before announcing the update.
