<p align="center">
  <img src="docs/icon.png" width="112" alt="">
</p>
<h1 align="center">Pastefin</h1>
<p align="center">
  <strong>Copy once. Paste wherever you need it.</strong><br>
  A floating shelf and encrypted clipboard history for macOS.
</p>
<p align="center">
  <a href="https://akhromets.github.io/pastefin/">Website</a> ·
  <a href="#install">Install</a> ·
  <a href="docs/GUIDE.md">User guide</a> ·
  <a href="#privacy">Privacy</a> ·
  <a href="#updates">Updates</a> ·
  <a href="DESIGN.md">Design notes</a>
</p>

<p align="center">
  <img src="docs/shelf.png" width="324" alt="Pastefin shelf with an appointment, an email address, a name and a link">
</p>

**[Pastefin 2.0.0](https://github.com/akhromets/pastefin/releases/tag/v2.0.0)** · [MIT](LICENSE) · [Contributing](CONTRIBUTING.md) · [Privacy policy](PRIVACY.md) · [Security](SECURITY.md)

## Copy once, use it again

Select a line in history with <kbd>⇧⌘V</kbd> and <kbd>↩</kbd>. Paste it again anywhere with <kbd>⌘V</kbd>. Ordinary picks stay on the clipboard by default. If automatic paste is off, press <kbd>⌘V</kbd> for the first paste too.

## Keep several copies in reach

Choose **Paste Options → Keep History Open** to paste from the list repeatedly. To work with a smaller set, choose **Paste Options → Open a Small Window…**, check the rows you need and click **Open Small Window**.

Copy a name, an email address and a link. Choose **Keep Last Four on Screen** from the menu bar. The shelf stays above your windows while you switch apps.

- **Drag** a card into a field or document that accepts drops. The shelf stays put.
- **Click** to paste into the active app with auto-paste enabled. Otherwise, click to copy, then press <kbd>⌘V</kbd>.
- **Reuse** any card as often as you like. New copies leave the shelf alone. Drag its header to move it.
- **Pick your own set** in history with <kbd>⌘D</kbd>. Use <kbd>⇧⌘D</kbd> for the four latest distinct items. The shelf holds up to nine.

<p align="center">
  <picture>
    <source media="(prefers-color-scheme: light)" srcset="docs/history-light.png">
    <img src="screenshot.png" width="540" alt="Pinned and recent items in clipboard history with Copy on the selected row">
  </picture>
</p>

## Fill a form in order

Choose **Paste Options → Paste in Order…**, click items in the desired order, then click **Paste first** or **Start sequence**. For a sequence with repeats, choose **⌘T → Recent Copies in Order… → Last 3 copies**. Review the list and choose **Paste in Order**. With auto-paste enabled, Pastefin inserts the first item immediately. Otherwise press <kbd>⌘V</kbd> for the first item too. Each subsequent <kbd>⌘V</kbd> inserts the next. This requires Accessibility. Use the menu bar to skip, go back or cancel.

The last nine captured events live in memory for this session. A → B → A stays A → B → A, even if B is pinned. Two quick copies of the same item count as one when double-copy pinning is on. Pauses and excluded copies break the sequence. Very fast programmatic copies can be missed, so check the preview.

## Install

**macOS 14+** · [Download 2.0.0 DMG](https://github.com/akhromets/pastefin/releases/download/v2.0.0/Pastefin-2.0.0.dmg) · [GitHub Releases](https://github.com/akhromets/pastefin/releases)

### Homebrew

Install from [our Homebrew tap](https://github.com/akhromets/homebrew-tap) and launch the menu bar app from Terminal.

```sh
brew install akhromets/tap/pastefin
pastefin
```

Homebrew builds Pastefin from the tagged source on your Mac. You need [Homebrew](https://brew.sh/) and the Xcode Command Line Tools (`xcode-select --install`). The first build can take a few minutes.

Quit any other copy before launching. Homebrew keeps the app in `$(brew --prefix pastefin)/libexec/Pastefin.app` and leaves Applications alone. The local build is ad hoc signed. macOS may ask again for Keychain or Accessibility access after you switch builds.

Quit Pastefin and use `brew upgrade akhromets/tap/pastefin` to update this installation. Run `brew test akhromets/tap/pastefin` to verify it.

### Other installation options

**Upgrading from Clipstack** — quit the old app and move its bundle out of Applications before installing Pastefin. Keep the original data folder and the **Clipstack History** key. macOS may request access to that key again. Use the DMG or build from source for the first renamed version. Older updaters look for Clipstack archives.

**From a release** — open `Pastefin-x.y.z.dmg`, drag Pastefin into Applications and eject the disk image. Use `~/Applications` if the system folder is read-only for your account. Keep just one installed copy. Starting with 1.4, release builds support Apple silicon and Intel Macs. The 2.0.0 release is locally signed without Apple notarization. macOS may block a downloaded copy.

**From source** — install the Xcode Command Line Tools with Swift 5.9 or later. For a local build with private-channel updates, run

```sh
./build.sh --install
```

The script runs the self-tests, signs the app locally, installs it in `~/Applications` and launches it. Quit any running copy before reinstalling.

**Upgrading from 1.4.0?** Install the DMG if your old build cannot check for updates. Pastefin 2.0 checks public releases without a GitHub account or CLI. Keep your existing Keychain item and history folder.

**Version 2.0** — choose **Start Clipboard History** to record new copies. **Not Now** keeps recording off across launches. To start later, use the menu bar.

Choose **Enable Auto-Paste** to open **System Settings → Privacy & Security → Accessibility**. Enable Pastefin there for automatic paste and queues. Without permission, choose an item and press <kbd>⌘V</kbd> yourself.

> [!TIP]
> Already using ⇧⌘V for “Paste and Match Style”? Change the history shortcut in **Settings**. You can also turn on **Open at login** there.

## Everyday shortcuts

| | |
| :--- | :--- |
| **Find a copy** | Open history and type `@chrome invoice`. Search includes text recognized in screenshots, in English and Russian. |
| **Keep a snippet** | Press <kbd>⌘C</kbd> twice quickly to pin it. Give it a searchable name with <kbd>⌘R</kbd> in history. |
| **Paste the previous copy** | Hold <kbd>⇧⌘</kbd>, tap <kbd>V</kbd> twice, then release. |
| **Clean up text** | Press <kbd>⌘T</kbd> for **Paste As**. Format JSON, remove tracking parameters or flatten line breaks. |
| **Undo a deletion** | Press <kbd>⌘Z</kbd> within six seconds while history is still open. |

[Explore all shortcuts, filters and mouse actions →](docs/GUIDE.md)

## Privacy

> [!IMPORTANT]
> **Ordinary text copies can be pinned, including local passwords.** Press ⌘C twice, name the pin with ⌘R and use ⌘I to reveal it. Detection can miss secrets. Use **Hide as Password** for a missed item, or turn on **Skip likely passwords and tokens** to exclude likely secrets from future captures.

- Pastefin encrypts the index and every saved clipboard format in `~/Library/Application Support/Clipstack` using AES-256-GCM. This covers pin names, images and OCR results. The **Clipstack History** key lives in macOS Keychain.
- Encryption protects stored content. Text can still appear in the system clipboard, an editor or the destination app. Use **Pause Recording** before copying anything you want to keep out of history.
- Pastefin skips concealed and transient clipboard types. **Settings → Privacy → Ignored Apps** uses the foreground app at capture time, so a fast app switch can affect attribution.
- The defaults keep up to 300 unpinned entries and expire them after seven days without use. Optionally set a storage limit for unpinned clipboard data in **Settings → History**. Pins survive **Clear History**. Delete them individually.
- Clipboard contents stay on your Mac. Direct builds contact GitHub for updates. Daily checks are off by default.

## Updates

Choose **Check for Updates…** in the menu bar, or enable **Check Daily for Updates**. A newer stable GitHub release appears as **Update to v…**. Choose **Install and Restart** to download and verify it.

**Public channel** — run `./build.sh --public` to build `build/public/Pastefin.app` without GitHub CLI or signing secrets. It reads public GitHub releases and verifies update archives with the project’s pinned public key. This channel requires a publicly accessible release feed. The local preview is ad hoc signed.

**Mac App Store preview** — run `./build.sh --store` for a sandboxed build with manual ⌘V and no external updater. See [tested workflows](docs/SANDBOX.md).

**Private channel only** — using several GitHub accounts? Open **Settings → Updates**, select a login with access to `akhromets/pastefin` and choose **Test Access**. This applies to checks and downloads. Your terminal keeps its active account. If the account is missing, run `gh auth login --hostname github.com` in Terminal, then click **Reload Accounts**. Signing in through GitHub CLI can change its active login. Use `gh auth switch` to switch the terminal back if needed.

Private releases require an up-to-date Homebrew installation of `gh`, signed in with access to this repository. The release must be built for your Mac and signed with the release key trusted by your installation. A new checkout generates its own key. Keep `.signing/` private and backed up.

[How to prepare a signed release →](docs/RELEASING.md)

<details>
<summary><strong>Build, test and troubleshoot</strong></summary>

Run `./build.sh` to create `build/Pastefin.app` without installing it. For a debug build, run

```sh
swift build
.build/debug/Pastefin --selftest
```

Tests use a private pasteboard, temporary history and an in-memory key. Set `CLIPSTACK_DATA_DIR` to isolate history during development. A normal app launch monitors the system clipboard after consent.

Version 1.2 and later migrate earlier history on first launch. Keep your original Keychain item and the **entire** data folder together for recovery. Copies of plaintext history in older backups are unaffected. Earlier builds cannot read the encrypted format.

If the key or index is unavailable, recording stops. Unlock your login keychain and check disk space. Run `~/Applications/Pastefin.app/Contents/MacOS/Pastefin --verify-history` to check the default store without printing clipboard content.

</details>

<details>
<summary><strong>Uninstall</strong></summary>

Disable **Open at login** and quit from the menu bar. For Homebrew, run `brew uninstall pastefin`. For a manual install, move Pastefin.app from your Applications folder to the Trash. To erase saved history too, remove `~/Library/Application Support/Clipstack`. To reset preferences, run `defaults delete dev.local.clipstack`.

</details>
