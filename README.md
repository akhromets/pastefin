<p align="center">
  <img src="site/icon.png" width="112" alt="">
</p>
<h1 align="center">Pastefin</h1>
<p align="center">
  <strong>Copy once. Paste wherever you need it.</strong><br>
  Searchable, encrypted clipboard history for macOS.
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
  <picture>
    <source media="(prefers-color-scheme: light)" srcset="site/history-light.png">
    <img src="site/history.png" width="1040" alt="Recent clipboard cards with search and pinned shortcuts">
  </picture>
</p>

**[Pastefin 2.3.0](https://github.com/akhromets/pastefin/releases/tag/v2.3.0)** · [MIT](LICENSE) · [Contributing](CONTRIBUTING.md) · [Privacy policy](PRIVACY.md) · [Security](SECURITY.md)

## Copy once, use it again

Press **⇧⌘V** and click a card. Or type to search, move with **↑ ↓** and press **Return**. If the card says **Copy**, press **⌘V** in the destination. Ordinary picks stay on the clipboard by default, ready for another **⌘V**.

**Only keep what you choose.** In **Settings → History**, set **Record** to **Only with shortcut**. Plain **⌘C** then stays an ordinary clipboard, and **⇧⌘C** copies the selection and saves it. You can change that shortcut, since some apps use ⇧⌘C themselves. Without Accessibility, or from the menu bar, **Save Clipboard to History** keeps what you just copied. Copying the same thing twice still pins it.

## Keep several copies in reach

Copy a name, an email address and a link. Choose **Keep Last Four on Screen** from the menu bar. Click or drag any of the cards across apps, in any order. New copies leave this window alone.

To pick your own set, **⌘-click** up to nine cards in history and press **⌘D**. To combine several pieces of text instead, select them in order and press **Return**.

<p align="center">
  <img src="site/shelf.png" width="324" alt="A floating window with four items kept on screen">
</p>

## Fill a form in order

**⌘-click** cards in the order you need, then click **Paste in Order** or press **⇧Return**. With auto-paste on, the first item goes in immediately. Otherwise press **⌘V** for the first item too. Each subsequent **⌘V** inserts the next. This requires Accessibility. Use the menu bar to skip, go back or cancel.

## Install

**macOS 14+** · Apple silicon and Intel · [Download 2.3.0 DMG](https://github.com/akhromets/pastefin/releases/download/v2.3.0/Pastefin-2.3.0.dmg) · [GitHub Releases](https://github.com/akhromets/pastefin/releases)

**From a release** — open `Pastefin-x.y.z.dmg`, drag Pastefin into Applications and eject the disk image. Use `~/Applications` if the system folder is read-only for your account. Keep just one installed copy.

The DMG is self-signed and not notarized, so macOS blocks the first launch. Open Pastefin once, then go to **System Settings → Privacy & Security**, scroll to the message about Pastefin, click **Open Anyway** and confirm.

### Homebrew

Install from [our Homebrew tap](https://github.com/akhromets/homebrew-tap) and launch the menu bar app from Terminal.

```sh
brew install akhromets/tap/pastefin
pastefin
```

Homebrew builds Pastefin from the tagged source on your Mac. You need [Homebrew](https://brew.sh/) and the Xcode Command Line Tools (`xcode-select --install`). The first build can take a few minutes.

Quit any other copy before launching. Homebrew keeps the app in `$(brew --prefix pastefin)/libexec/Pastefin.app` and leaves Applications alone. The local build is ad hoc signed. macOS may ask again for Keychain or Accessibility access after you switch builds.

Quit Pastefin and use `brew upgrade akhromets/tap/pastefin` to update this installation. Run `brew test akhromets/tap/pastefin` to verify it.

### From source

Install the Xcode Command Line Tools with Swift 5.9 or later, then run

```sh
./build.sh --public
```

The script runs the self-tests and signs the app locally with the hardened runtime. Quit any running copy and move `build/public/Pastefin.app` to `~/Applications`.

### First launch

Choose **Start Clipboard History** to record new copies. **Not Now** keeps recording off across launches. To start later, use the menu bar.

Choose **Enable Auto-Paste** to open **System Settings → Privacy & Security → Accessibility**. Enable Pastefin there for automatic paste and **Paste in Order**. Without permission, choose an item and press <kbd>⌘V</kbd> yourself.

> [!TIP]
> Already using ⇧⌘V for “Paste and Match Style”? Change the history shortcut in **Settings**. The first-launch window turns on **Open at login** unless you clear it.

## Everyday shortcuts

| | |
| :--- | :--- |
| **Find a copy** | Open history and type `@chrome invoice`. Search includes text recognized in screenshots. |
| **Keep a snippet** | Press <kbd>⌘C</kbd> twice quickly to pin it. Give it a searchable name with <kbd>⌘R</kbd> in history. |
| **Use a recent copy** | Hold ⌘ to see numbers. Press ⌘1 through ⌘9 to use a result directly. |
| **See the whole item** | Space opens a preview. Use ⇧Space while searching. Right-click or press ⌘T for actions. |
| **Select several** | <kbd>⌘</kbd>-click cards or press <kbd>⌘S</kbd>. The selection stays while you search. |
| **Undo a deletion** | Press <kbd>⌘Z</kbd> in history within five minutes. |

[Explore shortcuts and mouse actions →](docs/GUIDE.md)

## Privacy

> [!IMPORTANT]
> **Protected:** history is encrypted at rest, concealed and transient clipboard types (such as copies from password managers) are never recorded, and likely passwords are masked. **Not protected:** ordinary text copies, including passwords copied as plain text, are still stored (masked) and can be pinned. Detection can miss secrets. Use **Mask as Password** for a missed item, or turn on **Skip likely passwords and tokens** to exclude likely secrets from future captures.

- Pastefin encrypts the index and every saved clipboard format in `~/Library/Application Support/Clipstack` using AES-256-GCM. This covers pin names, images and OCR results. The **Clipstack History** key lives in macOS Keychain.
- Encryption protects stored content. Text can still appear in the system clipboard, an editor or the destination app. Use **Pause Recording** before copying anything you want to keep out of history.
- When Pastefin pastes a secret, it marks it concealed and current-host-only, so other clipboard managers and Universal Clipboard skip it.
- **Settings → Privacy → Ignored Apps** uses the foreground app at capture time, so a fast app switch can affect attribution.
- The defaults keep up to 300 unpinned entries and expire them after seven days without use. Optionally set a storage limit for unpinned clipboard data in **Settings → History**. Pins survive **Clear History**. Delete them individually.
- Clipboard contents stay on your Mac. Pastefin contacts GitHub only for updates. Daily checks are off by default.

## Updates

Choose **Check for Updates…** in the menu bar, or enable **Check Daily for Updates**. A newer stable GitHub release appears as **Update to v…**. Choose **Install and Restart** to download and verify it. For a Homebrew install, Pastefin tells you to run `brew upgrade akhromets/tap/pastefin` instead.

After an update, macOS asks for your login password so the new version can use **Clipstack History**, the key to your saved items. Enter it and choose **Always Allow**. This happens once per version, because Pastefin is not signed with an Apple Developer ID.

The installed version is shown in the menu, above **Check for Updates…**.

Every build reads public GitHub releases and verifies the update with the project’s pinned public key.

[How to prepare a signed release →](docs/RELEASING.md) · [Changelog](CHANGELOG.md)

<details>
<summary><strong>Build, test and troubleshoot</strong></summary>

Run `./build.sh` to create `build/Pastefin.app` without installing it. It is signed with a local certificate made on first use, so Accessibility survives rebuilds. For a debug build, run

```sh
swift build
.build/debug/Pastefin --selftest
```

Tests use a private pasteboard, temporary history, default settings and an in-memory key. `./tools/test-ui.sh` draws the windows with sample data and clicks through them. Set `CLIPSTACK_DATA_DIR` to isolate history in debug builds. A normal app launch monitors the system clipboard after consent.

Keep the **Clipstack History** Keychain item and the **entire** data folder together. History cannot be decrypted without the key.

If the key or index is unavailable, recording stops and Pastefin asks what to do. Unlock your login keychain, check disk space and choose **Try Again**. **Start Fresh** moves the unreadable history to a separate folder next to the original and begins a new one. Run `~/Applications/Pastefin.app/Contents/MacOS/Pastefin --verify-history` to check the default store without printing clipboard content.

</details>

<details>
<summary><strong>Uninstall</strong></summary>

Disable **Open at login** and quit from the menu bar. For Homebrew, run `brew uninstall pastefin`. For a manual install, move Pastefin.app from your Applications folder to the Trash. To erase saved history too, remove `~/Library/Application Support/Clipstack` and its key: `security delete-generic-password -s dev.local.clipstack.history`. To reset preferences, run `defaults delete dev.local.clipstack`.

</details>
