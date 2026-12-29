# Changelog

All notable changes to this project are documented in this file.

The format is based on [Keep a Changelog](https://keepachangelog.com/en/1.1.0/),
and this project adheres to [Semantic Versioning](https://semver.org/spec/v2.0.0.html).

## [Unreleased]

### Preview
- `v0.4.0-tailscale` pre-release (2026-12-21) from the `tailscale` branch: control your Mac from anywhere over Tailscale. The Mac listens on fixed port 52555 and shows a **Connect from Anywhere** menu section; the phones gain **Macs › Add Mac by Address**. Still end-to-end encrypted and paired. Not yet merged into `main`.

## [0.6.1] - 2026-12-29 (`macdrop` branch pre-release)

### Added
- **App menus in Controls (iPhone and Android):** touch and hold an app in **Controls › Apps** for a menu from the Mac. Browsers (Chrome, Brave, Edge, Vivaldi, Chromium, Safari) list their open tabs by window, with the current tab checked; tap one to bring it to the front. Also **New Tab**, **New Window** and the browser's private window (Incognito, InPrivate or Private). Other apps get **Switch To**, **New Window**, **Hide** and **Quit** (confirmed on the phone, never a force quit); apps that aren't running get **Open**.
- Protocol: new `appActions` host feature, `appActionsRequest` and `appActions` messages, and the `app.action` command (normal command response). Phones only use them with hosts that list `appActions`, so older Macs and phones keep working without re-pairing.

### Security
- Action IDs are opaque to the phone and parsed on the Mac into a fixed set of actions; the app must be running (or on the launch list for Open), tabs are looked up again, and scripts are built only from the Mac's own constants and validated numbers. Tab lists are capped at 50 and read off the main thread with a 2 second timeout.

## [0.6.0] - 2026-12-29 (`macdrop` branch pre-release)

### Added
- **Send to Mac (Android):** send photos, videos and any files to the paired Mac. Use **Share › MacRemote** from any app, or **Controls › Send to Mac** (**Photos & Videos** or **Files**). Up to 100 files at a time and 500 MB each, with per-file and overall progress ("23 of 100") and Cancel. If the phone isn't connected, it connects to the last Mac and sends when ready.
- **Mac:** received files are saved in **Downloads › MacDrop**; files sent together get their own folder (for example `Pixel 9 2026-12-29 at 17.05`). A silent notification ("Received 12 photos from Pixel 9") shows them in Finder, the menu lists **Recent Files**, and **Settings… › General › Receive Files from Phones** (on by default) turns it off.
- Protocol: new `files` host feature and `fileOffer`, `fileChunk`, `fileEnd`, `fileCancel` and `fileEvent` messages (256 KB chunks, at most 4 unacknowledged per file, SHA-256 verified). Phones only send them to hosts that list `files`, so older Macs and phones keep working without re-pairing.

### Security
- Received file names are sanitized (no paths, `..`, hidden names, control or direction characters), never overwrite existing files, are verified by size and SHA-256 before an atomic move into place, and are quarantined like downloads. Partial files are deleted on cancel, failure and disconnect.

## [0.5.1] - 2026-12-28

### Changed
- **Window (iPhone):** a split layout like the Trackpad tab. The Mac's screen sits right under the top bar, and the tool you pick fills the space below: big Trackpad and Keyboard tiles when nothing is open, the full trackpad with Left and Right Click, or the keyboard.
- **Window (iPhone):** the keyboard no longer covers the Mac's screen. The screen, the typing field and two rows of keys (modifiers, esc, tab, arrows, delete, return) all sit above the iPhone keyboard.
- **Window (iPhone):** one glass toolbar for View/Control, Fit, Trackpad, Keyboard and more, with clear selected states. In Control mode the screen gets an accent outline.

### Fixed
- **iPhone:** the app no longer crashes when you close it after using Window (iOS reported a crash on close).

The Mac and Android apps are unchanged from 0.5.0.

## [0.5.0] - 2026-12-24

### Added
- **Window**, a new tab on iPhone and Android: a live view of the Mac's screen.
  - Pinch to zoom and pan, double-tap to zoom in or out, **Fit to Screen**, full screen, and landscape while viewing.
  - **View** mode (fingers zoom and pan) and **Control** mode (tap clicks exactly where you tap, touch and hold right-clicks, drag moves the pointer, two fingers pan and zoom).
  - Built-in **Trackpad** and **Keyboard** panels, so you can control the Mac without leaving Window.
  - Display picker in the top bar when the Mac has more than one display.
  - **Pause Viewing** and **Stream Details** in the viewer menu. The **LIVE** badge shows the stream quality; tap it for resolution, frame rate, bitrate and latency.
- Adaptive streaming for Window: H.264 encoded with VideoToolbox on the Mac (hardware where available) and decoded in hardware on the phone (VideoToolbox on iPhone, MediaCodec on Android). Resolution, frame rate (up to 30 fps) and bitrate follow the network and recover gradually. Zooming in switches the stream to the display's native pixels so small text is really there. A still screen is re-sent sharper after a moment. On a slow network, frames are skipped rather than queued, so the picture stays current.
- **Trackpad** tab split view: when you come from Window, the live screen appears above a smaller trackpad. The button next to the Mac's name turns it on or off.
- Mac: while a phone is viewing, the menu-bar icon turns into an eye, and the menu shows **Screen visible on** with the phone's name and a **Stop** button. The phone then shows **Stopped on your Mac** with **Resume**.
- Mac: Screen Recording status under **Settings… › General › Permissions**, and a menu card that links to the setting the first time a phone opens Window.
- **Connection** setting on iPhone (**Macs › Connection**) and Mac (**Settings… › General**): **Automatic** (default; your Wi-Fi network first, direct Wi-Fi only if the Mac isn't found within about 4 seconds, and back to Wi-Fi when possible), **Wi-Fi Only**, or **Direct Wi-Fi**. The iPhone shows whether it's connected over your Wi-Fi network or direct Wi-Fi.
- Keyboard tab (iPhone and Android): a **Clear** button for the typed-text preview (it clears only the phone's preview, nothing on the Mac), the preview clears itself when it gets long, and a blinking cursor shows where you're typing.

### Changed
- iPhone: **Macs** moved from a tab into a sheet. Tap the Mac's name at the top of any screen, or **Choose a Mac** when nothing is connected.
- The direct Wi-Fi link (the one AirDrop, Sidecar and Universal Control share) is no longer used all the time. Earlier versions always kept it open, which could make AirDrop unreliable while MacRemote was running.
- UI text no longer uses em dashes.

### Fixed
- Many reliability fixes in screen streaming found in a full review before release, including: capture that could keep running after the phone left, streams that froze after recovering from a lost frame, a lost zoom position after rotating, resizing or opening the keyboard, the first frame missing on a still screen, choosing the wrong display, a hidden viewer still driving the stream quality, and quality flapping when zoom was held near the detail threshold.

### Security
- Window video travels inside the same paired, end-to-end encrypted session as every other command (X25519 pairing with a 6-digit code, ChaCha20-Poly1305 session). It never leaves the local network, and nothing is recorded or saved on the Mac or the phone.
- The Mac only captures while Window (or the Trackpad split view) is open on a paired phone. It stops a few seconds after you leave, when the phone disconnects, or when the Mac sleeps (and resumes on wake).
- Window needs the macOS **Screen & System Audio Recording** permission for MacRemote Host. It's separate from Accessibility and is only requested when you first use Window.

### Notes
- **Android: uninstall once before installing 0.5.0.** The 0.5.0 APK is signed with a new signing key, so Android won't install it over an earlier MacRemote APK. Uninstall the old app, install 0.5.0 and pair again. Later updates install normally.
- Window needs MacRemote Host 0.5.0 on the Mac. With an older host, the phone asks you to update it.

## [0.3.4] - 2026-12-21

### Changed
- Media tab on iPhone and Android: YouTube videos show as a 16:9 card, titles can wrap to two lines, and artwork width is clamped so the layout no longer breaks.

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

[Unreleased]: https://github.com/Eeman1113/MacRemote/compare/v0.5.0...HEAD
[0.5.0]: https://github.com/Eeman1113/MacRemote/compare/v0.3.4...v0.5.0
[0.3.4]: https://github.com/Eeman1113/MacRemote/compare/v0.3.3...v0.3.4
[0.3.3]: https://github.com/Eeman1113/MacRemote/compare/v0.3.2...v0.3.3
[0.3.2]: https://github.com/Eeman1113/MacRemote/compare/v0.3.1...v0.3.2
[0.3.1]: https://github.com/Eeman1113/MacRemote/compare/v0.3.0...v0.3.1
[0.3.0]: https://github.com/Eeman1113/MacRemote/compare/v0.2.0...v0.3.0
[0.2.0]: https://github.com/Eeman1113/MacRemote/compare/v0.1.0...v0.2.0
[0.1.0]: https://github.com/Eeman1113/MacRemote/releases/tag/v0.1.0
