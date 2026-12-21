# Mac App Store feasibility

Tested on macOS 27.0, Apple silicon. These are local ad hoc builds. Neither App Store Connect signing nor App Review has been tested.

| Workflow | Observed result |
| --- | --- |
| Clipboard capture and reuse | A second process wrote sample text to a unique named NSPasteboard. The sandbox read it, saved it to encrypted history and wrote it back. The other process verified the text and the app marker. Only the change counter was checked on the general clipboard. |
| Formats | Text, rich formats, image dimensions and file URL classification passed. Opening arbitrary original files or moving them between apps was not tested. |
| History | Search, pins, deletion, undo, retention, encryption, migration, restart with a test key and rejection of the wrong key passed. A separate temporary Keychain item passed a write/read/decrypt cycle and was scheduled for deletion on return. |
| OCR | Vision recognized a generated image containing SAMPLE. |
| Windows | AppKit rendered synthetic history, cards, preview, floating shelf, editor and three settings pages. Layout persistence and collapse assertions passed. No live target app was used. |
| Shortcuts | Registration and removal succeeded with a spare Carbon shortcut. Delivery of the configured shortcut while another app has focus is unverified. |
| Automatic paste and Paste in Order | Accessibility, event-posting and event-listening preflights all returned false for the lab identity. No permission was requested. Store builds omit event posting, tap creation and queue shortcuts. Choose an item and press ⌘V yourself. |
| Login and ignored apps | Login service status was queried only. Registration, user-selected app access and attribution with rapid app switching need live tests. |
| Updates | The Store build has no GitHub updater, update account tab or network client entitlement. |

A negative permission preflight on a new identity does not establish a platform-wide prohibition. Keep the manual workflow until a signed build has been tested under normal user permissions. See [Apple review guidelines](https://developer.apple.com/app-store/review/guidelines/) sections 2.4.5 and 2.5.14.

## Reproduce

Run from an interactive Mac desktop with Xcode. Quit any earlier lab instance first.

```sh
./build.sh --store
build/store/Pastefin.app/Contents/MacOS/Pastefin --selftest
./tools/test-sandbox.sh
```

The first build is an optimized Store preview. The lab adds diagnostics and synthetic UI fixtures. Both are signed with App Sandbox and read-only access to files selected by the user for the ignored-app picker. They use separate bundle identifiers, defaults, Keychain services and containers. The direct version's history is not imported. Lab output is in build/sandbox.log and the lab container’s temporary directory.

## Before TestFlight

Use a dedicated macOS account and a development-signed bundle. On the minimum and latest supported systems, confirm consent denial survives restart, then allow recording. Copy A, B and A from TextEdit. Reuse B twice in another app with ⌘V. Repeat with the shelf, rich text, screenshots and Finder files. Check ignored apps, concealed copies, login after reboot and Keychain persistence across a signed upgrade. Check screen-reader labels, App Store privacy disclosures, required-reason API declarations and encryption export questions before submission.
