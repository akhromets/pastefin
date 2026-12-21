# Pastefin Design Lab

A native macOS 14+ comparison of three history windows. All fields, clips and pastes belong to a disposable demo session. The lab has its own application identifier and uses no Pastefin history, Keychain, global hotkeys or system pasteboard API.

From the repository root, run

```sh
./prototypes/mac/build.sh --snapshot
open "build/Pastefin Lab.app"
```

The build runs session and keyboard checks. The optional snapshot step renders eight example states in `build/lab/`. Use a Mac with Xcode installed.

| Key | Interaction |
| --- | --- |
| ⌘1 | Quick List. A single click pastes and closes the list. |
| ⌘2 | Preview. Select first, then confirm or keep the item visible. |
| ⌘3 | Card Strip. Click to paste repeatedly without dismissing the cards. |
| Tab / ⇧Tab | Move between the simulated contact fields. |
| ↑ ↓ / Return | Navigate and use an item. In selection mode, Return toggles membership. |
| ⌘V | Repeat the most recent ordinary paste or advance a sequence. |
| ⌘F | Reopen history and focus search. This also ends a sequence. |
| ⌘P | Toggle the pin on the selected item. |
| ⌘I | Reveal or mask a synthetic secret in Preview. |
| ⌘R | Reset the sample session. |

**Try it** — Choose **Select multiple**, then select Mira Chen, her email and her website in that order. Choose **Paste in order**, then press Tab and ⌘V twice in succession to fill the remaining fields. Reset and try **Keep on screen** instead. Click any field, then any saved item, as many times as you like.

The contact fields are simulated insertion targets. The image sample inserts its descriptive label. The reusable panel stays inside the lab window. Closing the lab discards changes.
