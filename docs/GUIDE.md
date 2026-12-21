# Pastefin user guide

[Back to Pastefin](../README.md)

## First launch

If you installed from the DMG, macOS blocks the first launch because the app is not notarized. Open Pastefin once, then go to **System Settings → Privacy & Security**, scroll to the message about Pastefin, click **Open Anyway** and confirm.

Choose **Start Clipboard History** to save future copies. **Not Now** keeps capture off, including after a restart. You can start later from the menu bar. **Open Pastefin at login** is on in that window, so history keeps working after a restart. Turn it off there or later in Settings.

## The history window

Press **⇧⌘V**. The newest copy is on the left. Click a card or press **Return** to use the selected one. If it says **Copy**, press **⌘V** in the destination. Pressing the history shortcut again moves the selection. Releasing the keys does nothing.

- Type to search. Try `@safari invoice` to narrow a search by app. Use **↑ ↓** while typing or **← →** when the search is empty.
- Hold **⌘** to see numbers. **⌘1** through **⌘9** use the corresponding result immediately.
- **Space** opens a preview with the full text. Use **⇧Space** when searching. **Esc** dismisses the preview, cancels a selection or closes history.
- **⌥Return** reverses your usual formatting preference for one paste.
- Opening Pastefin again from Finder or Spotlight also shows history. Use it when the menu bar icon is hidden. **⌘,** opens Settings from there.
- Right-click a card or press **⌘T** for actions. **⌘⌫** deletes the selection. **⌘Z** or **Undo Delete** brings back the last deletion for five minutes, even if you close history in between. Deleting something else or quitting Pastefin makes it final.
- VoiceOver reads each card with its app, age and place in the selection. It never reads the text of a hidden item.

## Reuse items across windows

Choose **Keep Last Four on Screen** in the menu bar, or press **⇧⌘D** in history. The four most recent distinct entries, including recaptured pins, appear first in a small floating window. In history **⌘D** adds only your selection. The window holds nine items and drops the oldest ones when full. Removing a card or closing the window leaves your history unchanged.

Drag the header to move it. Click a card to paste into the active window, or drag it onto a compatible field. A card with several files carries all of them. Without automatic paste, click to copy and press **⌘V** to insert. New copies do not reshuffle the cards. A click ends **Paste in Order** if it is running.

**⌘-click** to select cards in any order. **Shift-click** selects a range. From the keyboard, **⌘S** selects or deselects the current card (it does not pin or save it), and **⇧** with an arrow key extends the selection. The numbers stay while you search, so you can collect items from several searches. The button on the right shows how many are selected. **Esc** cancels.

Use **⌘D** to keep the selection on screen. For text, **Return** combines the numbered cards with line breaks.

## Paste in order

Select multiple cards, then click **Paste in Order** or press **⇧Return**. With auto-paste on, Pastefin inserts the first item immediately. Otherwise press **⌘V** for the first item too. Each **⌘V** advances once. The menu bar lets you skip, go back or stop.

For repeated copies such as A → B → A, right-click one card and choose **Paste in Order** when available. Pick a count and review the sequence. Pastefin remembers up to nine recent copy events in memory. Pauses and excluded copies break the sequence.

## Pins and private text

Click a pinned name beside search to use it. **Pinned** shows every pin. Right-click there to change their order. Pins keep their own order while the main history stays chronological.

Ordinary text is saved by default. Press **⌘C twice** to pin a local password, or select it in history and press **⌘P**. Use **⌘R** to give the pin a searchable name. **⌘I** toggles visibility in the preview. For a simple password that looks like ordinary text, choose **Mask as Password**. Concealed copies from password managers remain excluded.

**Settings → Privacy → Skip likely passwords and tokens** is optional and off by default. When enabled, it changes what gets recorded. A matching new text copy stays on the system clipboard and stops **Paste in Order**. It never enters history. Detection is heuristic. Images, old copies and deliberate edits are outside this filter.

Masked values can still be pasted. Search matches their names and source apps. The mask can show a short prefix. Use **Stop Masking** to remove it.

History files are encrypted with a key in macOS Keychain. Keep the **Clipstack History** key even when reinstalling. Losing the key makes the existing encrypted history unreadable.

The optional disk limit removes the oldest unpinned entries first. Lowering any limit in Settings shows how many items will go before removing them. The limit counts saved clipboard formats, excluding pins, the JSON index and pending deletions. It is off by default.

## Edit text

**Edit Text…** (**⌘E**) opens a small editor, handy for pinned snippets. Save with **⌘S**. Saving or pressing **Esc** takes you back to the same place in history. If you press **Esc** with unsaved changes, Pastefin warns you first. A hidden item stays covered until you choose **Show and Edit**. If the text now matches another item, the two become one and keep the pin and name.

## Your clipboard stays yours

Items you pick from history or from the floating window stay on the clipboard for repeated **⌘V** by default. Enable **Restore the clipboard after pasting** to return to the previous clipboard after a second. A single masked item requests restoration automatically when auto-paste is available. A newer copy always wins. Manual copying and **Paste in Order** can leave sensitive values on the clipboard.

## Text in images

Screenshots and images are recognized on your Mac, so search finds them by the words in them.
Pastefin tries the languages from **System Settings → General → Language & Region** first, then English and Russian. It can detect other languages that Apple Vision supports.
Right-click an image → **Paste Text from Image** or **Copy Text from Image**.

## Settings

Open **Settings…** from the Pastefin menu in the menu bar.

- **General** controls startup, shortcuts and pasting. A global shortcut to start or stop **Paste in Order** is unset by default. Assign one under **Keyboard Shortcuts** if you want it. Check the message under **Paste automatically** to see whether a click pastes directly or copies to the clipboard.
- **History** controls what is recorded, pinning by copying twice, storage limits and expiration. **Record: Every copy** keeps everything you copy. **Only with shortcut** keeps only what you save with **⇧⌘C** (changeable) or **Save Clipboard to History** in the menu; ⌘C stays an ordinary clipboard and copying twice still pins. Clearing history keeps pinned items.
- **Privacy** controls which new copies Pastefin skips. Use **+** to ignore an app and **−** to resume recording from it.

<img src="privacy.png" width="540" alt="Privacy settings with sensitive content filtering and ignored apps">

## Open at login

The first-launch window offers it. You can also change **Open at login** in Settings or run this command in Terminal.

```bash
~/Applications/Pastefin.app/Contents/MacOS/Pastefin --login-item on
```

`off` turns it off, `status` shows the current setting.

## Accessibility permission

Accessibility lets Pastefin copy your selection with **⇧⌘C**, paste automatically and paste in order. Without it, use **⌘C** followed by **Save Clipboard to History** when recording by shortcut. Choose an item and press **⌘V** to paste.

Turn it on in **System Settings → Privacy & Security → Accessibility → Pastefin**. The **Open Accessibility Settings…** button in Settings → General
(or **Enable Auto-Paste…** in the menu-bar menu) opens that page for you. You don't need to restart Pastefin afterwards.

## Clipboard permission

Recent versions of macOS can ask before an app reads the clipboard. Pastefin needs **Allow** to notice new copies. If access is refused, the menu bar icon turns into a warning sign. Choose **Allow Clipboard Access…** in the menu to open the right page in System Settings.
