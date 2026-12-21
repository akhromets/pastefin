# Pastefin user guide

[Back to Pastefin](../README.md)

## First launch

Version 1.4.0 records on launch. In 2.0, choose **Start Clipboard History** to save future copies. **Not Now** keeps capture off, including after a restart. You can start later from the menu bar. The Store preview uses manual ⌘V. Automatic paste, sequences and GitHub updates below apply to direct builds.

## The history window

**⇧⌘V** opens a single list on the monitor you're working on (the one with the active window, not the mouse):

- **Pinned items** are always at the top, so the things you use every day are never lost. After five, the rest fold
  into **+N** on the fifth row, so recent copies stay in view. Click it to see them all. Search always looks
  through all of them.
- Below a thin line come your **recent copies**, newest first. The newest one is selected when the window opens.

## Paste something you copied earlier

- Click a row or use the arrow keys and press **↩**. With preview open, double-click to confirm. If the button says **Copy**, press **⌘V** in the destination.
- Fastest of all, hold-to-cycle (like ⌘Tab): hold **⇧⌘** and press **V**. Each press moves one item further back, and
  releasing ⇧⌘ pastes it. **⇧⌘V V** pastes your previous copy, and **⇧⌘V V V** the one before that.
- Hold **⌘** to see the numbers, then press **⌘1…⌘9** to paste that row.

## Reuse items across windows

Choose **Paste Options → Keep History Open** or press **⌘K**. Click a row, switch to another field or app and click any row again. Press **⇧⌘V** to focus the open panel again. Click **Done** to close history or press **Esc** while it has focus.

For a smaller panel, choose **Paste Options → Open a Small Window…**, check up to nine rows and click **Open Small Window**.

For a sequence, choose **Paste Options → Paste in Order…**. Numbers follow your clicks, even across searches. Click a numbered row again to remove it. Choose **Paste first** to insert the first item immediately or **Start sequence** if auto-paste is disabled.

## Floating shelf

Choose **Keep Last Four on Screen** in the menu bar, or press **⇧⌘D** in history. The four most recent distinct entries, including recaptured pins, move to the front of the shelf. In history **⌘D** adds only your selection. The shelf holds nine entries, dropping older cards from the shelf when full. Removing a card or closing the shelf leaves your history unchanged.

Drag the header to move it. Click a card to paste into the active window, or drag it onto a compatible field. Without automatic paste, click to copy and press **⌘V** to insert. New copies do not reshuffle the shelf. A click ends an active queue.

## Paste several things in order

Choose **⌘T → Recent Copies in Order… → Last 3 copies** in history, check the order and choose **Paste in Order**. For counts 2–9, **⇧⌘number** opens the same review if macOS does not reserve that shortcut. With auto-paste on, the first item goes in immediately after confirmation. With auto-paste off, press **⌘V** for the first item too. Each **⌘V** advances once. Use the menu-bar controls to skip an item or put the previous one back at the front. This leaves text already inserted in the target app alone.

The last nine capture events are kept in memory. Repeated values and pins keep their places. A pinning double-copy counts once. A pause, excluded copy or restart breaks the sequence. Edits and deletions invalidate affected earlier events. Very fast changes between polls can be missed.

For an immediate manual series, select several rows and press **⇧↩**. With a single unpinned row selected this uses the visible recent rows from that point through the newest. Filters apply to this selection. Pinned selections use list order.

If you copy something between pastes, it joins the end of the queue. A queue that sits untouched for 10 minutes
resets itself.

## Pinned: what you use every day

- **Press ⌘C twice** when you copy something worth keeping: it's pinned right away, and a short "Pinned" note confirms
  it. (Turn this off in Settings if you double-press ⌘C out of habit.)
- Or right-click an item → **Pin** (or **⌘P**). It moves to the top of the list. The history limit never pushes it out,
  and **Clear History** (in Settings) never removes it.
- **Name…** (**⌘R**) gives it a label, for example "SQL: active orders". The label is shown in the list and is
  searchable. Naming an unpinned item pins it.
- Choose **+N more** to expand the pinned list or **Show Less** to collapse it. Pastefin remembers this preference, large thumbnails and the preview pane across launches.
- Change the order by dragging pins, or with **⌥⌘↑ / ⌥⌘↓**.

## Short memory: junk goes away by itself

You never have to decide anything when you copy. Unpinned items are forgotten a week after you last copied or
pasted them. What you use stays, and what you pinned stays forever. Change the period (a day, a week, a month or
never) in Settings → **History**.

To delete something right now, hover over it and click **×**, or select it and press **⌘⌫**. Changed your mind?
Click **Undo Delete** at the bottom of the list, or press **⌘Z**, within six seconds, before closing the window. Pinned items have no ×,
so a stray click can't remove a snippet you use every day. Delete them with right-click → **Delete**.

History files are encrypted with a key in macOS Keychain. Keep the **Clipstack History** key even when reinstalling. Losing the key makes the existing encrypted history unreadable.

The optional disk limit is applied on the next capture, oldest unpinned entries first. The limit counts saved clipboard formats, excluding pins, the JSON index and pending deletions. It is off by default.

## With the mouse

Use the cards button next to the filter for larger thumbnails and source details. Press **Space** for a side preview, or **⇧Space** while searching.

- **Click** to use an item. With preview open, click to inspect and double-click to use it. **×** on the row under the pointer deletes it.
- **Right-click** an item, or click **…** in the preview corner, to see every action. Each one shows its keyboard
  shortcut, so you can pick the shortcuts up over time.
- **Drag** an item into another app to drop it there. Drag pins to reorder them.
- The **filter** icon next to the search field filters by **Pinned Only**, by type (text, links, images, files)
  and by app. From the keyboard, type `@idea`, `@chrome` and so on in the search field. You can mix this with words,
  e.g. `@idea select`.

## Passwords and tokens

Ordinary text is saved by default. Press **⌘C twice** to pin a local password, or select it in history and press **⌘P**. Use **⌘R** to give the pin a searchable name. **⌘I** toggles visibility in the preview. For a simple password that looks like ordinary text, choose **Hide as Password**. Concealed copies from password managers remain excluded.

**Settings → Privacy → Skip likely passwords and tokens** is optional and off by default. When enabled, it changes what gets recorded. A matching new text copy stays on the system clipboard and cancels any active queue. It never enters history. Detection is heuristic. Images, old copies and deliberate edits are outside this filter.

By default, likely secrets are masked. Hidden text is excluded from search, but names and source apps still match. Masking leaves hints in the list and preview.

- a token shows its public prefix: `ghp_••••••••`, `sk-••••••••`;
- a password shows its first two characters: `Xy••••••••` (one for short passwords, none for very short ones).

There are always eight dots, so the mask doesn't give the length away. A hidden item is still stored and pastes as
usual. Click the dots in the preview (or press **⌘I**) to reveal it while it's selected. If something was hidden by
mistake, right-click → **Not a Password — Don't Hide**. To hide something yourself, use **Hide as Password**.
If you give a pinned password a name, the list shows the name and the password stays hidden.

## Paste As…

Right-click → **Paste As** (or **⌘T**) pastes a transformed copy. The stored item itself doesn't change. The options
are: trim whitespace, single line, UPPERCASE / lowercase, Capitalize Each Word, pretty or compact JSON (key order is
kept), link without tracking (`utm_*`, `fbclid`…) and decode `%20`. Only options that would change something are shown.

## Edit text

**Edit Text…** (**⌘E**) opens a small editor, handy for pinned snippets. Save with **⌘S**.

## Your clipboard stays yours

Ordinary history and shelf picks stay on the clipboard for repeated **⌘V** by default. Enable **Restore the clipboard after pasting** to return to the previous clipboard after a second. Single masked history and shelf picks request restoration automatically when auto-paste is available. A newer copy always wins. Manual copying and queues can leave sensitive values on the clipboard.

## Text in images

Screenshots and images are recognized on your Mac (English and Russian), so search finds them by the words in them.
Right-click an image → **Paste Text from Image**.

## Settings

Open **Settings…** from the Pastefin menu in the menu bar.

- **General** controls startup, double-copy pinning, shortcuts and pasting. Check the message under **Paste automatically** to see whether a click pastes directly or copies to the clipboard.
- **History** controls storage limits and expiration. Clearing history keeps pinned items.
- **Privacy** controls which new copies Pastefin skips. Use **+** to ignore an app and **−** to resume recording from it.

- **Updates** (private builds only) selects a saved GitHub CLI login for private release checks and downloads. The default follows the active account. Pick a specific login to keep Pastefin independent of account switches in Terminal. Click **Test Access** to check repository access. Only the login name is saved by Pastefin.

<img src="updates.png" width="540" alt="Update account and Test Access in Settings">

<img src="privacy.png" width="540" alt="Privacy settings with sensitive content filtering and ignored apps">

## Keys in the history window

| Keys | Action |
|---|---|
| typing | search: every word must match |
| `↑ ↓`, `⇧↑ ⇧↓` | select, extend the selection |
| `⌘K` | toggle Keep history open |
| `⌘L` | toggle Paste in order, then use ↩ to add or remove a row |
| `Space` / `⇧Space` | toggle the preview with an empty search / while searching |
| `↩` | paste (several selected items are pasted as one text, one per line) |
| `⇧↩` | paste the selected series or visible recent range, one per ⌘V |
| `⌥↩` | paste with or without formatting (the opposite of your default) |
| `⌘1…⌘9` | paste row N (hold ⌘ to see the numbers) |
| `⌘D` / `⇧⌘D` | add selection / float recent copies |
| `⇧⌘2…⇧⌘9` | review the last N capture events |
| `⌘C` | copy without pasting |
| `⌘P` | pin or unpin |
| `⌘R` | name (and pin) |
| `⌥⌘↑ ⌥⌘↓` | reorder pins |
| `⌘E` | edit text |
| `⌘T` | actions menu, including **Paste As** |
| `⌘I` | show or hide a password |
| `@app` in search | only items copied from that app |
| `⌘⌫` | delete |
| `⌘Z` | undo the last delete |
| `Esc` | close the history panel |

Pasting from history doesn't reorder the list, so the numbers stay put.

You can change the shortcuts in Settings (Pastefin menu → **Settings…**). You can also start a queue up front with
**⌃⌘C**, but you don't have to.

> In Chrome, Slack and some other apps, ⇧⌘V means "paste and match style". Pastefin takes that shortcut over,
> the same way Paste does. To paste without formatting, use `⌥↩` in the history window, or turn on plain-text
> pasting in Settings.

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
