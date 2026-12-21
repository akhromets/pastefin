# Contributing to Pastefin

Use a Mac with Xcode and macOS 14 or later. Keep interface copy in English and prefer native AppKit controls. Start with a small change and explain which clipboard workflow it improves.

```sh
swift build
.build/debug/Pastefin --selftest
./build.sh --public
./build.sh --store
```

These commands build locally without installing or registering a login item. The tests use temporary encrypted stores and named pasteboards. A normal launch of the direct app shares the installed app’s identity and history. Use the [sandbox lab](docs/SANDBOX.md) for isolated UI checks.

For pull requests, list the macOS version, build variant and checks run. For interface changes include light and dark screenshots made with synthetic copies. Test keyboard navigation and manual paste without Accessibility. Keep signing material, local notes and real clipboard data out of patches and logs.

See [Security](SECURITY.md) for private reports. Contributions are under the [MIT License](LICENSE).
