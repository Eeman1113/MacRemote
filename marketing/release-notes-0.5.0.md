<!--
Release title (suggested): MacRemote 0.5.0: Window, see and control your Mac's screen from your phone
Alternative: MacRemote 0.5.0: your Mac's screen, live on your iPhone or Android
Tag: v0.5.0 (from main). Paste everything below this comment as the release body. Do not include this comment.
-->
**MacRemote: remotely control your Mac from anywhere in your room.** A free, open-source app that turns your iPhone or Android phone into a trackpad, keyboard and media remote for your Mac, and now a live view of its screen. Local network only, end-to-end encrypted, no account. [Website](https://eeman1113.github.io/MacRemote/) · [Setup guide](https://github.com/Eeman1113/MacRemote#quick-start) · [Window guide](https://eeman1113.github.io/MacRemote/see-mac-screen-on-iphone/)

![MacRemote Window: the Mac's screen live on an iPhone](https://raw.githubusercontent.com/Eeman1113/MacRemote/main/docs/assets/window/window-hero.jpg)

**Quick downloads** (the same files under names that always point to the latest release): `MacRemoteHost.dmg` (Mac, universal), `MacRemoteHost-Intel.dmg`, `MacRemote.apk` (Android), `MacRemote.ipa` (iPhone, unsigned).

> **Android users: uninstall the old app once before installing 0.5.0.** This APK is signed with a new key. See **Upgrading** below.

---

**New: Window, your Mac's screen on your phone**

A new tab on iPhone and Android that shows the Mac's screen live.

- **Zoom into small text:** pinch to zoom and pan, double-tap to zoom in or out, Fit to Screen. When you zoom in, the stream switches to the display's native pixels, so the text is really there.
- **View or Control:** View mode only zooms and pans. In Control mode a tap clicks exactly where you tap, touch and hold right-clicks, drag moves the pointer, two fingers pan and zoom.
- **Trackpad and keyboard built in:** open either panel without leaving Window.
- **Every display:** pick which display to show from the top bar.
- **Full screen and landscape.**
- **Screen above the trackpad:** go from Window to the Trackpad tab and the live screen sits above a smaller trackpad. The button next to the Mac's name turns it on or off.

| | How it works |
|---|---|
| Encoding | H.264 with VideoToolbox on the Mac (hardware where available) |
| Decoding | Hardware: VideoToolbox on iPhone, MediaCodec on Android |
| Adapts to Wi-Fi | Bitrate, frame rate (up to 30 fps) and resolution follow the network and recover gradually |
| Readable when zoomed | Switches to the display's native pixels when you zoom in |
| Still screen | Re-sent sharper after a moment |
| Stays live | Late frames are skipped, not queued |
| Stream details | Tap the **LIVE** badge: resolution, fps, bitrate, latency |

**Privacy, the short version**
- Same pairing (X25519, 6-digit code) and the same encrypted session (ChaCha20-Poly1305) as every other command.
- The video stays on your local network. No cloud. Nothing is recorded or saved on the Mac or the phone.
- The Mac only captures while Window (or the Trackpad screen view) is open. It stops a few seconds after you leave, when the phone disconnects, or when the Mac sleeps, and resumes on wake.
- While someone is viewing, the Mac's menu-bar icon turns into an eye, the menu shows who is watching and has a **Stop** button, and macOS shows its own recording indicator.
- Window needs the macOS **Screen & System Audio Recording** permission for MacRemote Host. It's separate from Accessibility and is only asked for the first time you open Window.

**Also new**
- **Connection setting** on iPhone (Macs › Connection) and Mac (Settings… › General): **Automatic** (default) uses your Wi-Fi network first and only tries direct Wi-Fi if the Mac isn't found within about 4 seconds, then moves back to Wi-Fi when it can. Also **Wi-Fi Only** and **Direct Wi-Fi**. **This fixes AirDrop being unreliable while MacRemote was open**: earlier versions always kept the direct Wi-Fi link open, which AirDrop shares.
- **iPhone: Macs is now a sheet.** Tap the Mac's name at the top of any screen, or **Choose a Mac**.
- **Keyboard (iPhone and Android):** a **Clear** button for the typed-text preview (clears only the phone's preview), the preview clears itself when it gets long, and a blinking cursor shows where you're typing.

**Fixed**
- Many reliability fixes to screen streaming from a full review before release: capture that could outlive the session, streams that froze after recovering from a lost frame, lost zoom after rotating or opening the keyboard, a missing first frame on a still screen, display selection, and quality flapping near the zoom threshold.

---

### Upgrading

- **Mac:** install `MacRemoteHost-0.5.0.dmg` over the old version. Window needs this version; an older host makes the phone show **Update MacRemote Host**. If Accessibility stops working after the update, remove MacRemote Host from the Accessibility list with **−** and add it again.
- **Android: uninstall once.** `MacRemote-0.5.0.apk` is signed with a new signing key, so Android won't install it over an earlier MacRemote APK. Uninstall MacRemote, install 0.5.0, and pair with your Mac again (you can remove the old entry under **Trusted Devices** on the Mac). Later updates install normally.
- **iPhone:** build from Xcode as before, or sideload `MacRemote-0.5.0.ipa` with Sideloadly or AltStore. Your pairing is kept.

**Downloads**
- `MacRemoteHost-0.5.0.dmg`: Mac app for any Mac, Intel or Apple Silicon, on macOS 15 Sequoia or newer.
- `MacRemoteHost-0.5.0-Intel.dmg`: Intel-only build, a smaller download.
- `MacRemote-0.5.0.apk`: Android 8 or newer. Uninstall the old version first (see above).
- `MacRemote-0.5.0.ipa`: iPhone (iOS 26.1 or newer), unsigned.

### Known limitations

- **Local network only.** Window, like the rest of MacRemote, works on your Wi-Fi network (or a nearby direct Wi-Fi link on iPhone). It isn't an internet remote desktop.
- **Screen Recording permission required** for Window, and macOS may ask you from time to time to confirm it again.
- **Smoothness and latency depend on your Wi-Fi.** Up to 30 fps, less when zoomed in or on a busy network. On displays wider than 4096 pixels, zoomed-in detail is capped at 4096 pixels.
- **Colour accuracy and HDR aren't goals.** Window is tuned for readable text and quick clicks.
- **No audio streaming.**
- **iPhone app isn't on the App Store.** Build it with Xcode or sideload the `.ipa` (free Apple ID installs last 7 days). The Mac app still isn't notarized: open it the first time with right-click › Open.

**Full changelog:** [CHANGELOG.md](https://github.com/Eeman1113/MacRemote/blob/main/CHANGELOG.md) · [v0.3.4...v0.5.0](https://github.com/Eeman1113/MacRemote/compare/v0.3.4...v0.5.0)
