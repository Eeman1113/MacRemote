# Changelog

All notable changes to this project are documented in this file.

The format is based on [Keep a Changelog](https://keepachangelog.com/en/1.1.0/),
and this project adheres to [Semantic Versioning](https://semver.org/spec/v2.0.0.html).

## [Unreleased]

### Preview
- `v0.4.0-tailscale` pre-release (2026-12-21) from the `tailscale` branch: control your Mac from anywhere over Tailscale. The Mac listens on fixed port 52555 and shows a **Connect from Anywhere** menu section; the phones gain **Macs › Add Mac by Address**. Still end-to-end encrypted and paired. Not yet merged into `main`.

## [0.3.3] - 2026-12-21

### Added
- MacBook-style trackpad gestures on iPhone and Android: pinch to zoom, two-finger swipe for Back/Forward, three-finger tap for Look Up, three/four-finger swipes for Mission Control, App Exposé and switching Spaces, and four-finger spread for Show Desktop.
- **Macs › Trackpad Gestures** lists the gestures; **Swipe Between Pages** can be turned off there.
- Unsigned `MacRemote-0.3.3.ipa` for sideloading with Sideloadly or AltStore.

### Changed
- Mac host updated so Mission Control and Spaces gestures respond reliably.

## [0.3.2] - 2026-12-21

### Added
- The Mac host runs on Intel Macs and on macOS 15 Sequoia or newer. `MacRemoteHost-0.3.2.dmg` is universal; `MacRemoteHost-0.3.2-Intel.dmg` is a smaller Intel-only build.

### Changed
- On macOS 15 the menu uses standard macOS styling; the Liquid Glass look appears on macOS 26.
- Android APK rebuilt with the new version number (no functional changes from 0.3.1).

## [0.3.1] - 2026-12-21

### Added
- Android: **Macs › Help › Share Log**, **Copy Log** and **Clear Log** for diagnostics (connection events and crashes; no keys and nothing you typed), plus a Share Log button on the error card.
- Mac: paired phones, iPhone and Android, are listed by name under **Trusted Devices**.

### Changed
- Android reconnects faster: it remembers the Mac's last address and tries every address the Mac advertises.
- Mac wording says "phone" instead of "iPhone" throughout.

### Fixed
- Android reconnects automatically after pressing Home, switching apps, turning the screen off or swiping the app away; a failed first attempt is retried.

## [0.3.0] - 2026-12-21

### Added
- **MacRemote for Android** (Android 8+), with the same Media, Trackpad, Keyboard, Controls and Macs tabs. It pairs with the same MacRemote Host as the iPhone app.

## [0.2.0] - 2026-12-21

### Added
- YouTube now-playing info, artwork and seeking in Chrome and Safari (any tab, any window). Requires "Allow JavaScript from Apple Events" in the browser.
- Mac and iPhone hints when a browser setting blocks track info.

### Fixed
- The Trusted iPhones list on the Mac was empty.
- The Accessibility permission now survives app updates (signed with a stable developer identity).

## [0.1.0] - 2026-12-20

### Added
- First release: MacRemote Host menu-bar app for macOS 26 (ad-hoc signed) and the iPhone app, built from source with Xcode.
- Media, Trackpad, Keyboard, Controls and Macs tabs; Bonjour discovery; paired, end-to-end encrypted local control.

[Unreleased]: https://github.com/Eeman1113/MacRemote/compare/v0.3.3...HEAD
[0.3.3]: https://github.com/Eeman1113/MacRemote/compare/v0.3.2...v0.3.3
[0.3.2]: https://github.com/Eeman1113/MacRemote/compare/v0.3.1...v0.3.2
[0.3.1]: https://github.com/Eeman1113/MacRemote/compare/v0.3.0...v0.3.1
[0.3.0]: https://github.com/Eeman1113/MacRemote/compare/v0.2.0...v0.3.0
[0.2.0]: https://github.com/Eeman1113/MacRemote/compare/v0.1.0...v0.2.0
[0.1.0]: https://github.com/Eeman1113/MacRemote/releases/tag/v0.1.0
