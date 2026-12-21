# Pastefin design notes

Pastefin is for moving several things between apps without planning ahead. These principles guide the 2.x design. For everyday use, see the [user guide](docs/GUIDE.md).

## Copy first, decide later

- **No arming.** By default every ⌘C is recorded once you allow history, so you never switch on a mode before copying. Paste in order, items kept on screen and combining text all work on copies you have already made. If you would rather choose, **Only with shortcut** records just what you save with ⇧⌘C.
- **⇧⌘V opens history.** One strip of cards, newest on the left. Click or press Return to use a card. A pick stays on the clipboard for another ⌘V.
- **Paste goes where you were typing.** The history panel takes keyboard focus without activating Pastefin. It opens on the screen of the front window, not wherever the mouse is.
- **Stable numbers.** Using a card does not reorder the strip, so ⌘1–⌘9 stay predictable. Pins keep their own order.
- **Nothing you did gets lost by accident.** A selection survives searching, a typed name survives a click elsewhere, a deletion can be undone for five minutes, and unsaved edits ask first.
- **Short memory, not curation.** By default, unpinned copies expire seven days after their last use. Pressing ⌘C twice pins something worth keeping.

## Every shortcut has a mouse path

Keys are faster, never required. Select several cards and buttons appear to combine them or paste them in order. Every card action is in the right-click menu, which also shows its shortcut so the keys are learned on the way. The items kept on screen work by click and drag. Without Accessibility, a click copies and you press ⌘V. Global shortcuts use physical key codes, so they work with any keyboard layout. Only the history shortcut is active by default. The save shortcut joins it when you record only what you choose. VoiceOver reads cards, selection and messages, but never a hidden text. Small text keeps a contrast of at least 4.5.

## Private by default

- **Encrypted at rest.** The index and every saved format are encrypted with AES-256-GCM. The key lives in macOS Keychain.
- **Concealed copies are never recorded.** Pastefin skips concealed and transient clipboard types and common password managers.
- **Passwords are masked, not dropped.** Likely secrets stay usable but appear as dots with a short hint, such as a token prefix (`ghp_`) or the first character or two. The dots are a fixed length, so they don't reveal how long the secret is. You can always mask or unmask an item yourself.
- **Secrets don't spread.** When Pastefin pastes a secret, it marks it concealed and current-host-only. Other clipboard managers and Universal Clipboard skip it.
- **No account, no analytics.** Clipboard contents never leave the Mac. Update checks go to GitHub, and downloads are verified against a pinned key.

## Minimal interface

The window shows only search, pinned names and cards. Everything else is in the right-click and **…** menus. Numbers appear only while ⌘ is held. Rare settings live in Settings, not in the menu bar menu. Interface text is short, plain English, and controls are native AppKit.

## Code map

`PasteboardMonitor` reads the clipboard and applies filters. `HistoryStore` and `HistoryCipher` keep the encrypted history. `PanelController` and `HistoryTile` draw the strip. `Shelf` is the floating set of cards. `Paster` writes the clipboard and sends ⌘V. `QueueController` handles paste in order. `Updater` checks signed GitHub releases. `SettingsWindow` holds the preferences.
