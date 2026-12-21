Pastefin processes clipboard history on your Mac. It has no analytics, advertising or Pastefin account. It does not upload clipboard contents.

Recording

Pastefin checks for new copies only after you choose Start Clipboard History. It can save text, links, rich content, images, file references, other clipboard formats, timestamps and the apparent source app. Apple Vision reads text in images on the Mac for search. The source app is inferred from the foreground window and can be wrong.

The menu bar shows recording or pause status. Choose Pause Recording → Until I Resume to stop capture indefinitely. Ignored Apps and the optional password filter in Settings → Privacy can reduce what is saved. Detection is imperfect. By default suspected secrets are stored and masked. Concealed and transient copies are skipped. Avoid copying sensitive material while recording.

Storage and deletion

History and pins are encrypted on disk with AES-256-GCM. The key is stored in macOS Keychain. Preferences such as ignored apps are stored separately in user defaults. Encryption does not hide data from a running app, the system clipboard, Universal Clipboard, backups or destinations where you paste. When Pastefin pastes a secret, it marks it concealed and current-host-only, so other clipboard managers and Universal Clipboard skip it.

The default limits are 300 unpinned items and seven days of inactivity. Pins remain until you delete them. Use Settings → History to clear unpinned items. Delete pins separately. Clearing history does not erase the system clipboard or old backups.

Permissions and connections

In direct builds, optional Accessibility access allows automatic paste and handling Command-V during a sequence. The Store preview uses manual paste. Open at login is optional.

Direct builds contact GitHub when you check for updates, download a release or enable daily checks. GitHub receives ordinary connection data including your IP address. Public builds use no GitHub login. Private builds use the local GitHub CLI and may save the selected login name in preferences. Store builds have no GitHub updater.

For privacy questions contact the maintainer at github.com/akhromets/pastefin. Never include clipboard contents, history files or keys in a report.
