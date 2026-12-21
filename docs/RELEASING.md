# Releasing Pastefin

`./tools/release.sh` checks that the release public key matches `tools/update-public-key.txt`. Pastefin reads the most recent 100 GitHub releases, skips drafts and prereleases, and picks the highest newer `vMAJOR.MINOR.PATCH` tag. A commit or tag alone does not trigger an update.

## Signing material

Use the original signing checkout and back up `.signing/` securely. Its local certificate gives macOS a consistent app identity. Its independent Ed25519 key, `update.key`, signs the update ZIP. Losing the key means users must reinstall by hand to trust a new one. Never upload that directory or copy private keys to client Macs.

New checkouts generate a random keychain password in `.signing/local-password`. For an older keychain, put its current password in that file with mode 0600 and no extra lines. If you rotate the password in Keychain Access, update the file at the same time. Never delete an existing keychain as a migration shortcut. The signing keychain is locked again after each signing and locks itself after 5 minutes.

Release builds include arm64 and x86_64 and are signed with the hardened runtime and the local certificate. They are not notarized. Regular development builds target the host.

## Prepare locally

1. Increment `VERSION` (for example, `2.1.1`). Keep all three components numeric with no leading zeros. Add the changes to [CHANGELOG.md](../CHANGELOG.md).
2. Run `./tools/test-ui.sh`, then `./tools/release.sh`. It runs self-tests, signs the bundle, creates and verifies the update ZIP and signature, then mounts the DMG read-only and compares its app with the original. Nothing is published in this step.
3. Confirm that the installed app and the build trust the same public key. Run this for each bundle and compare the output.

```sh
plutil -extract ClipstackUpdateKey raw ~/Applications/Pastefin.app/Contents/Info.plist
plutil -extract ClipstackUpdateKey raw build/Pastefin.app/Contents/Info.plist
```

## Publish

Before the first publication of a branch or release, review commits, screenshots and release assets for private information and run a secret scanner over the history.

Commit and push the reviewed source, then run from that same clean commit with an authorized GitHub CLI account.

```sh
./tools/release.sh --publish
```

This checks for a clean checkout at the pushed main commit, rebuilds, and attaches the DMG, ZIP, ZIP signature and SHA256SUMS.txt to a new GitHub Release. It then runs `./tools/update-links.sh`, which points the README and website at the new version. Commit and push those two files. Doing it after publishing keeps the download links working the whole time.

Check that the release is visible without GitHub credentials. On the previous installed version, check for updates and approve the restart. Verify the new version, pins, recording pause and auto-paste. If launch fails, quit Pastefin and reinstall a compatible build made with the original signing directory. The bundle swap is atomic, but there is no automatic rollback after a failed launch.

## Homebrew tap

After publishing a stable tag, update `Formula/pastefin.rb` in [akhromets/homebrew-tap](https://github.com/akhromets/homebrew-tap). Check that the tag points to the release commit. Download its GitHub source tarball, run `shasum -a 256` on it and update the URL and SHA-256 together. Make sure `build.sh --public` still works inside Homebrew’s build sandbox. Verify a fresh install and `brew test akhromets/tap/pastefin` before announcing the update. Homebrew users update with `brew upgrade`, and the app's update check tells them so.

## Before wider distribution

For broad distribution, sign with a Developer ID, notarize and staple, then test the downloaded DMG and an upgrade from the previous version on a clean Mac. Test on macOS 14 and the current macOS.
