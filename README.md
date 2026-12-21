# Clipstack

A clipboard manager for macOS. Copy as usual. Later, paste anything from your history, or paste a whole series
of copies in order. It lives in the menu bar. [DESIGN.md](DESIGN.md) explains why it works the way it does.

![History window](screenshot.png)

## Install

You need the Command Line Tools; Xcode is not required.

```bash
./build.sh --install
```

This builds the app, runs the self-tests, copies `Clipstack.app` to `~/Applications` and launches it.
To build without installing, run `./build.sh`. The app ends up in `build/Clipstack.app`.

## Using it

The menu-bar icon has just a few items: **Open History**, **Pause Recording**, **Settings…** and **Quit**.

Copy as usual. There's nothing to switch on first, because Clipstack remembers every copy.

### The history window

**⇧⌘V** opens a single list on the monitor you're working on (the one with the active window, not the mouse):

- **Pinned items** are always at the top, so the things you use every day are never lost. After five, the rest fold
  into **+N** on the fifth row, so recent copies stay in view. Click it to see them all. Search always looks
  through all of them.
- Below a thin line come your **recent copies**, newest first. The newest one is selected when the window opens.

### Paste something you copied earlier

- Pick an item with the arrow keys and press **↩**, or double-click it.
- Fastest of all, hold-to-cycle (like ⌘Tab): hold **⇧⌘** and press **V**. Each press moves one item further back, and
  releasing ⇧⌘ pastes it. **⇧⌘V V** pastes your previous copy, and **⇧⌘V V V** the one before that.
- Hold **⌘** to see the numbers, then press **⌘1…⌘9** to paste that row.

### Paste several things in order

You copied A, B and C as usual, without any preparation. Now:

1. Press **⇧⌘V**, select **A** (the earliest of the series) and press **⇧↩**. A is pasted.
2. Keep pressing plain **⌘V**: B comes next, then C. After the last item, everything goes back to normal.

Or in one go: **⇧⌘V**, then **⇧⌘3** pastes your last three copies in order.

If you copy something between pastes, it joins the end of the queue. A queue that sits untouched for 10 minutes
resets itself.

### Pinned: what you use every day

- **Press ⌘C twice** when you copy something worth keeping: it's pinned right away, and a short "Pinned" note confirms
  it. (Turn this off in Settings if you double-press ⌘C out of habit.)
- Or right-click an item → **Pin** (or **⌘P**). It moves to the top of the list. The history limit never pushes it out,
  and **Clear History** (in Settings) never removes it.
- **Name…** (**⌘R**) gives it a label, for example "SQL: active orders". The label is shown in the list and is
  searchable. Naming an unpinned item pins it.
- Change the order by dragging pins, or with **⌥⌘↑ / ⌥⌘↓**.

### Short memory: junk goes away by itself

You never have to decide anything when you copy. Unpinned items are forgotten a week after you last copied or
pasted them. What you use stays, and what you pinned stays forever. Change the period (a day, a week, a month or
never) in Settings → **History**.

To delete something right now, hover over it and click **×**, or select it and press **⌘⌫**. Changed your mind?
Click **Undo Delete** at the bottom of the list, or press **⌘Z**, while the window is open. Pinned items have no ×,
so a stray click can't remove a snippet you use every day. Delete them with right-click → **Delete**.

### With the mouse

The window is deliberately quiet: a search field, the list and a preview.

- **Double-click** pastes. **×** on the row under the pointer deletes it.
- **Right-click** an item, or click **…** in the preview corner, to see every action. Each one shows its keyboard
  shortcut, so you can pick the shortcuts up over time.
- **Drag** an item into another app to drop it there. Drag pins to reorder them.
- The **filter** icon next to the search field filters by **Pinned Only**, by type (text, links, images, files)
  and by app. From the keyboard, type `@idea`, `@chrome` and so on in the search field. You can mix this with words,
  e.g. `@idea select`.

### Passwords are hidden, not deleted

Anything that looks like a password or a token is hidden, with just enough left to tell what it is:

- a token shows its public prefix: `ghp_••••••••`, `sk-••••••••`;
- a password shows its first two characters: `Xy••••••••` (one for short passwords, none for very short ones).

There are always eight dots, so the mask doesn't give the length away. A hidden item is still stored and pastes as
usual. Click the dots in the preview (or press **⌘I**) to reveal it while it's selected. If something was hidden by
mistake, right-click → **Not a Password — Don't Hide**. To hide something yourself, use **Hide as Password**.
If you give a pinned password a name, the list shows the name and the password stays hidden.

### Paste As…

Right-click → **Paste As** (or **⌘T**) pastes a transformed copy. The stored item itself doesn't change. The options
are: trim whitespace, single line, UPPERCASE / lowercase, Capitalize Each Word, pretty or compact JSON (key order is
kept), link without tracking (`utm_*`, `fbclid`…) and decode `%20`. Only options that would change something are shown.

### Edit text

**Edit Text…** (**⌘E**) opens a small editor, handy for pinned snippets. Save with **⌘S**.

### Your clipboard stays yours

After you paste from history, Clipstack puts back what you had copied yourself a second later. You can turn this
off in Settings.

### Text in images

Screenshots and images are recognized on your Mac (English and Russian), so search finds them by the words in them.
Right-click an image → **Paste Text from Image**.

### Keys in the history window

| Keys | Action |
|---|---|
| typing | search: every word must match |
| `↑ ↓`, `⇧↑ ⇧↓` | select, extend the selection |
| `↩` / double-click | paste (several selected items are pasted as one text, one per line) |
| `⇧↩` | paste this item and everything copied after it, one per ⌘V |
| `⌥↩` | paste with or without formatting (the opposite of your default) |
| `⌘1…⌘9` | paste row N (hold ⌘ to see the numbers) |
| `⇧⌘1…⇧⌘9` | paste the last N copies in order |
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
| `Esc` | clear the search; press again to close |

Pasting from history doesn't reorder the list, so the numbers stay put.

You can change the shortcuts in Settings (Clipstack menu → **Settings…**). You can also start a queue up front with
**⌃⌘C**, but you don't have to.

> In Chrome, Slack and some other apps, ⇧⌘V means "paste and match style". Clipstack takes that shortcut over,
> the same way Paste does. To paste without formatting, use `⌥↩` in the history window, or turn on plain-text
> pasting in Settings.

## Open at login

Turn it on in Settings, or from a terminal:

```bash
~/Applications/Clipstack.app/Contents/MacOS/Clipstack --login-item on
```

`off` turns it off, `status` shows the current setting.

## Accessibility permission

Clipstack needs this permission to press ⌘V for you and to paste a series in order. Without it, history still
works: the item goes to the clipboard and you press ⌘V yourself.

Turn it on in **System Settings → Privacy & Security → Accessibility → Clipstack**. The **Allow…** button in Settings
(or **Enable Auto-Paste…** in the menu-bar menu) opens that page for you. You don't need to restart Clipstack afterwards.

> `build.sh` signs the app with its own local certificate. The certificate lives in a separate keychain in
> `.signing/`, and your login keychain isn't touched. Because the signature stays the same, the permission survives
> rebuilds. If you delete `.signing/`, a new certificate is created and you'll have to grant the permission once more.

## Privacy

- Clipstack never records passwords that password managers mark as concealed (the nspasteboard.org convention).
  It also ignores copies from Keychain Access, Passwords, 1Password, Bitwarden, KeePassXC, LastPass, Dashlane and
  Enpass. You can add or remove apps in Settings → **Ignore apps**.
- A password copied from a regular app (an IDE, a terminal, an email) is recorded, but shown as dots. To get rid of
  it, delete it (**⌘⌫**) or pause recording beforehand.
- **Pause Recording** in the menu pauses for 10 minutes or an hour, then resumes on its own.
- Unpinned items are forgotten after a week by default (see *Short memory*).
- History stays on this Mac, in `~/Library/Application Support/Clipstack` with 0600 permissions. Nothing is sent
  over the network.
- Whatever is on the clipboard when Clipstack starts is not recorded.

On a work Mac with corporate security software (EDR, DLP), check that a utility like this is allowed to record the
clipboard and send keystrokes.

## Uninstall

```bash
pkill -x Clipstack; rm -rf ~/Applications/Clipstack.app ~/Library/Application\ Support/Clipstack; defaults delete dev.local.clipstack
```

The signing keychain is in `.signing/` inside the project folder. Delete that folder too if you no longer need it.

## Development

- Run `swift build`, then `.build/debug/Clipstack --selftest`. This tests capture and history logic on a private
  pasteboard and never touches your real clipboard.
- `CLIPSTACK_DATA_DIR=/some/path` points the app at a separate data folder for experiments.
- The UI is AppKit with no SwiftUI, because the Command Line Tools ship without the SwiftUI macro plugins.
