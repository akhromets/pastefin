# Pastefin 2.0 publication checklist

The MIT license covers the code. Source is public. Version 2.0 is distributed through GitHub Releases. No binary here has been approved for the Mac App Store.

## Release review

- Review all branches, tags, commit author and committer email addresses, screenshots, release assets, issues, pull requests and Actions logs for private information. Review asset provenance and third-party notices. Run a dedicated secret scanner over the full publishing history.
- Old build scripts contain a shared local signing keychain password. Rotate the password on existing signing machines before opening that history. Preserve the certificate and independent update key. If publishing a clean snapshot, keep the private history backed up and verify that old refs and releases remain private.
- Enable private vulnerability reporting and verify the route in SECURITY.md. Publish a stable policy URL and confirm the bundled policy matches.
- Build from a clean checkout on macOS 14 and current macOS. Run the sandbox matrix and review the manual steps in [SANDBOX.md](SANDBOX.md).
- Sign direct distribution with Developer ID, notarize and staple before broad distribution. Check the downloaded DMG on a clean Mac and test upgrades from the previous version.
- Check the GitHub feed without credentials after public staging. Verify a valid signed ZIP, a damaged archive and a rollback. Confirm the first upgrade from a private installation on a Mac without access to the old repository.

Use [RELEASING.md](RELEASING.md) for channels and signing. Keep signing keys and local builds outside Git.
