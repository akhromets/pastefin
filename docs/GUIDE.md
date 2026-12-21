# Pastefin user guide

[Back to Pastefin](../README.md)

## First launch

Version 1.4.0 records on launch. In 2.0, choose **Start Clipboard History** to save future copies. **Not Now** keeps capture off, including after a restart. You can start later from the menu bar. The Store preview uses manual ⌘V. Automatic paste, sequences and GitHub updates below apply to direct builds.

## The history window

Press **⇧⌘V**. The newest copy is on the left. Click a card or press **Return** to use the selected one. If it says **Copy**, press **⌘V** in the destination. Pressing the history shortcut again moves the selection. Releasing the keys does nothing.

- Type to search. Try `@safari invoice` to narrow a search by app. Use **↑ ↓** while typing or **← →** when the search is empty.
- Hold **⌘** to see numbers. **⌘1** through **⌘9** use the corresponding result immediately.
- **Space** opens a preview. Use **⇧Space** when searching. **Esc** dismisses the preview, cancels a selection or closes history.
- **⌥Return** reverses your usual formatting preference for one paste.
- Right-click a card or press **⌘T** for actions. **⌘⌫** deletes the selection. **⌘Z** restores it within six seconds while history stays open.

## Reuse items across windows

Choose **Keep Last Four on Screen** in the menu bar, or press **⇧⌘D** in history. The four most recent distinct entries, including recaptured pins, move to the front of the shelf. In history **⌘D** adds only your selection. The shelf holds nine entries, dropping older cards from the shelf when full. Removing a card or closing the shelf leaves your history unchanged.

Drag the header to move it. Click a card to paste into the active window, or drag it onto a compatible field. Without automatic paste, click to copy and press **⌘V** to insert. New copies do not reshuffle the shelf. A click ends an active queue.

**⌘-click** to select cards in any order. **Shift-click** selects a range. Use **⌘D** to keep the selection on screen. For text, **Return** combines the numbered cards with line breaks.

## Paste in order

Select multiple cards and press **⇧Return**. With auto-paste on, Pastefin inserts the first item immediately. Otherwise press **⌘V** for the first item too. Each **⌘V** advances once. The menu bar lets you skip, go back or cancel.

For repeated copies such as A → B → A, right-click one card and choose **Paste in Order** when available. Pick a count and review the sequence. Pastefin remembers up to nine recent copy events in memory. Pauses and excluded copies break the sequence.

## Pins and private text

Click a pinned name beside search to use it. **Pinned** shows every pin. Right-click there to change their order. Pins keep their own order while the main history stays chronological.

Ordinary text is saved by default. Press **⌘C twice** to pin a local password, or select it in history and press **⌘P**. Use **⌘R** to give the pin a searchable name. **⌘I** toggles visibility in the preview. For a simple password that looks like ordinary text, choose **Mask as Password**. Concealed copies from password managers remain excluded.

**Settings → Privacy → Skip likely passwords and tokens** is optional and off by default. When enabled, it changes what gets recorded. A matching new text copy stays on the system clipboard and cancels any active queue. It never enters history. Detection is heuristic. Images, old copies and deliberate edits are outside this filter.

Masked values can still be pasted. Search matches their names and source apps. The mask can show a short prefix. Use **Stop Masking** to remove it.

History files are encrypted with a key in macOS Keychain. Keep the **Clipstack History** key even when reinstalling. Losing the key makes the existing encrypted history unreadable.

The optional disk limit is applied on the next capture, oldest unpinned entries first. The limit counts saved clipboard formats, excluding pins, the JSON index and pending deletions. It is off by default.

## Edit text

**Edit Text…** (**⌘E**) opens a small editor, handy for pinned snippets. Save with **⌘S**.

## Your clipboard stays yours

Ordinary history and shelf picks stay on the clipboard for repeated **⌘V** by default. Enable **Restore the clipboard after pasting** to return to the previous clipboard after a second. Single masked history and shelf picks request restoration automatically when auto-paste is available. A newer copy always wins. Manual copying and queues can leave sensitive values on the clipboard.

## Text in images

Screenshots and images are recognized on your Mac (English and Russian), so search finds them by the words in them.
Right-click an image → **Paste Text from Image** or **Copy Text from Image**.

## Settings

Open **Settings…** from the Pastefin menu in the menu bar.

- **General** controls startup, double-copy pinning, shortcuts and pasting. Check the message under **Paste automatically** to see whether a click pastes directly or copies to the clipboard.
- **History** controls storage limits and expiration. Clearing history keeps pinned items.
- **Privacy** controls which new copies Pastefin skips. Use **+** to ignore an app and **−** to resume recording from it.

- **Updates** (private builds only) selects a saved GitHub CLI login for private release checks and downloads. The default follows the active account. Pick a specific login to keep Pastefin independent of account switches in Terminal. Click **Test Access** to check repository access. Only the login name is saved by Pastefin.

<img src="updates.png" width="540" alt="Update account and Test Access in Settings">

<img src="privacy.png" width="540" alt="Privacy settings with sensitive content filtering and ignored apps">

## Open at login

Turn it on in Settings, or from a terminal:

```bash
~/Applications/Pastefin.app/Contents/MacOS/Pastefin --login-item on
```

`off` turns it off, `status` shows the current setting.

## Accessibility permission

Pastefin needs this permission to press ⌘V for you and to paste a series in order. Without it, history still
works: the item goes to the clipboard and you press ⌘V yourself.

Turn it on in **System Settings → Privacy & Security → Accessibility → Pastefin**. The **Open Accessibility Settings…** button in Settings → General
(or **Enable Auto-Paste…** in the menu-bar menu) opens that page for you. You don't need to restart Pastefin afterwards.
