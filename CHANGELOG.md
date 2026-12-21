# Changelog

## 2.3.1

- The menu shows the installed version.
- The update window says that macOS will ask for your login password after the restart, and why.

## 2.3.0

- **Selecting several items** works with search and the keyboard: the selection stays while you type or move, ⌘S selects a card, ⇧ with an arrow extends, and the button shows how many are selected.
- **Undo Delete** lasts five minutes and survives closing history. Before, it was six seconds.
- The preview shows the full text instead of the first 20,000 characters.
- Clicking elsewhere keeps a name you typed. The editor warns before it drops unsaved changes.
- Closing the editor returns to the same card and search in history instead of closing everything.
- The editor keeps a hidden item covered until you choose **Show and Edit**.
- The first-launch window says when unused items expire and turns on **Open at login** unless you clear it.
- An empty history window has a button to start, resume or allow recording.
- VoiceOver reads each card, the selection, search results and messages. Small text is easier to read in both themes.
- ⌘W and ⌘Q work in Settings. Return no longer confirms a deletion.
- Only a real address is labelled **Email**. Fresh copies say **now**.
- Clearer names: **Paste in Order** instead of queue, **Keep on Screen** instead of shelf.
- **Paste Together** keeps the concealed mark when one of the items was masked by hand. Before, only passwords Pastefin recognized itself were marked.
- With **Only with shortcut**, an ordinary copy of a password no longer shows a message, a refused save no longer carries over to the next copy, and an image copied twice is searchable right away.
- Search stays fast on long histories.
- Dragging a card with several files carries all of them.
- Opening Pastefin again from Finder or Spotlight shows history, even when the menu bar icon is hidden. ⌘, in history opens Settings.
- If history can't be opened, Pastefin offers to try again, show the folder or start fresh. The old files are kept.
- Lowering a storage limit works right away and says how many items it removes.
- Text recognition uses your Mac's languages and detects others.
- If macOS refuses clipboard access, the menu bar says so and links to the setting.
- Editing an item into a copy of another one merges them. A timed pause says when recording resumes.
- `--selftest` uses default settings in memory and no longer touches yours.
- Removed the private GitHub CLI update channel and the Mac App Store preview. Every build updates from public releases.

## 2.2.0

- **Record only what you choose:** Settings → History → Record → Only with shortcut. ⌘C stays an ordinary clipboard; ⇧⌘C (changeable) copies and saves, and **Save Clipboard to History** in the menu keeps the current clipboard. Copying twice still pins.
- The queue shortcut can be removed with a button next to it.
- Selecting two or more cards shows a **Paste in Order** button next to **Together**. ⇧Return still works.
- The global queue shortcut is unset by default. Assign one in Settings under **Keyboard Shortcuts**.
- Secrets that Pastefin pastes are marked concealed and current-host-only, so other clipboard managers and Universal Clipboard skip them.
- Builds are signed with the hardened runtime.
- For Homebrew installs, **Check for Updates…** points to `brew upgrade akhromets/tap/pastefin`.
- `./tools/release.sh` builds the public update channel by default.
- Auto-paste works into apps without a document window (Finder desktop, launcher panels, menu bar popovers). If a paste can't go ahead, the item stays on the clipboard for a manual ⌘V.
- Fewer false alarms from password detection: words like `disk-usage` or "bearer instrument" are no longer masked.
- ⌘⌫ in the search field deletes the typed text, not clips.
- Upgrading from an old version no longer stops at launch when one stored file is missing or stale; only that format is dropped.
- Copying, combined pastes and queue pastes count as use, so short memory keeps those items.
- Undo after copying the same thing again no longer creates a duplicate. Copying the same item again later adds it to a running queue.
- Faster history with images and long lists: thumbnails and the password check are cached.
- `CLIPSTACK_DATA_DIR` works only in debug builds. The release signing keychain locks after signing.

## 2.1.0

A single clipboard strip and explicit paste selection.

## 2.0.0

- Public updates from GitHub Releases, with no GitHub account or CLI.
- Recording starts only after you choose **Start Clipboard History**. **Not Now** is remembered across launches.
- New icon.

**Upgrading from 1.4.0:** if your build cannot check for updates, install the 2.0 DMG over it. Keep your Keychain item and history folder.

## 1.4.0

Redesigned history window, persistent layouts and a per-app GitHub account for the private update channel. Recording started on launch.

## 1.3.1

Floating shelf, encrypted history and signed updates. Since 1.3 the app is called Pastefin instead of Clipstack.

**Upgrading from Clipstack:** quit the old app and move it out of Applications, then install Pastefin from the DMG or from source. Older updaters look for Clipstack archives, so the first renamed version must be installed by hand. The bundle ID, the data folder (`~/Library/Application Support/Clipstack`) and the **Clipstack History** Keychain key keep their old names. macOS may ask for access to the key again.

## 1.2

History is encrypted at rest and earlier plaintext history is migrated on first launch. Earlier builds cannot read the encrypted format. Plaintext copies in older backups are unaffected.
