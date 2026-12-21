# MacRemote

A local-first iPhone and Android remote for your Mac: media, trackpad, keyboard, system and app controls, with a Liquid Glass UI.
It doesn't use the cloud, an account or a subscription. Control traffic stays on your local network and is end-to-end encrypted.

| Part | What it does |
|---|---|
| **MacRemote Host** (macOS 15+, Intel or Apple Silicon) | A menu-bar app. It advertises itself over Bonjour, approves pairings, and posts media, pointer and keyboard events. |
| **MacRemote** (iOS 26.1+) | The remote. It has Media, Trackpad, Keyboard, Controls (volume, brightness, lock, sleep, apps) and Macs tabs. |
| **MacRemote for Android** (Android 8+) | The same remote for Android phones, with the same tabs. It pairs with the same MacRemote Host; you don't change anything on the Mac. |
| **MacRemoteKit** | A shared Swift package with the wire protocol, pairing and session crypto, framing and the command router. It has 38 tests. |

## What you need
- A Mac running **macOS 15 (Sequoia) or newer**, Intel or Apple Silicon. On macOS 15 it uses standard macOS styling; the Liquid Glass look needs macOS 26.
- An iPhone running **iOS 26.1 or newer**, plus a USB cable
- **Xcode 26 or newer** on the Mac (free from the Mac App Store), needed to put the app on your iPhone
- A free **Apple ID**
- The iPhone and the Mac on the **same Wi-Fi network**

There are two apps: **MacRemote Host** runs on the Mac, and **MacRemote** runs on the iPhone. Set up the Mac first.

---

## Part A — Set up the Mac

### A1. Install MacRemote Host
1. Go to [Releases](https://github.com/Eeman1113/MacRemote/releases) and download the newest `MacRemoteHost-x.y.z.dmg`. It runs on both Intel and Apple Silicon Macs. There's also an Intel-only `MacRemoteHost-x.y.z-Intel.dmg` if you prefer a smaller download for an Intel Mac.
2. Double-click the DMG and drag **MacRemote Host** onto the **Applications** folder.
3. Open **Applications**, **right-click** MacRemote Host, choose **Open**, then click **Open** again.
   The app isn't notarized by Apple, so a normal double-click is blocked the first time. If macOS still refuses, go to System Settings › Privacy & Security, scroll down and click **Open Anyway**.
4. A **remote icon** appears in the menu bar at the top right. The app has no Dock icon; it lives in the menu bar.

### A2. Allow Accessibility (required)
This lets the app press media keys and move the pointer. Without it, the trackpad, keyboard, play/pause and lock don't work.
1. Click the remote icon in the menu bar, then **Open Accessibility Settings**.
2. In System Settings › Privacy & Security › Accessibility, turn on **MacRemote Host**.
   - If it isn't listed: click **+**, go to **Applications**, choose **MacRemote Host**, and click **Open**. Then turn it on.
3. Click the menu-bar icon again. The orange **"Accessibility access needed"** card should be gone.
   - **Still showing?** Select MacRemote Host in the list, click **−** to remove it, then add it again with **+** and turn it on. This happens after installing a new version over an old one.

### A3. (Optional) Open at login
In the menu bar, click **Settings…** › **General** and turn on **Open at Login**.

### A4. (Optional) Show what's playing on YouTube
Play/pause/next work in any app without this. These steps add the **title, artwork and timeline** for YouTube:
- **Chrome:** in the menu bar, go to **View › Developer › Allow JavaScript from Apple Events** and make sure it's checked.
- **Safari:** in the menu bar, go to **Safari › Settings › Advanced** and turn on **Show features for web developers**. Then go to **Develop › Developer Settings** and turn on **Allow JavaScript from Apple Events**.
- The first time it runs, macOS asks *"MacRemote Host wants to control Google Chrome / Safari / Music / Spotify"*. Click **OK** each time.
  If you clicked **Don't Allow** by mistake, go to System Settings › Privacy & Security › Automation › MacRemote Host and turn the app back on.

---

## Part B — Put the app on your iPhone
Apple doesn't let anyone install an iPhone app outside the App Store without signing it, so you build it with your own free Apple ID. It takes about 10 minutes the first time.

### B1. Get the code and open it in Xcode
1. Install **Xcode** from the Mac App Store and open it once. Let it install its extra components, and when asked, also install the **iOS platform**.
2. Open **Terminal** and run:
   ```sh
   git clone https://github.com/Eeman1113/MacRemote.git
   cd MacRemote
   open MacRemote.xcodeproj
   ```

### B2. Sign in and choose your team
1. In Xcode, go to **Xcode › Settings… › Accounts**, click **+** › **Apple ID**, and sign in.
2. In the left sidebar, click the blue **MacRemote** project at the top.
3. Under **TARGETS**, select **MacRemote** (the iPhone app) and open the **Signing & Capabilities** tab.
4. Make sure **Automatically manage signing** is checked, then set **Team** to *"Your Name (Personal Team)"*.
5. If you see **"Failed to register bundle identifier"**, change **Bundle Identifier** to something unique, such as `com.yourname.macremote`.

### B3. Prepare the iPhone
1. Plug the iPhone into the Mac with the cable. Unlock it and tap **Trust This Computer**, then enter your passcode.
2. On the iPhone, go to **Settings › Privacy & Security › Developer Mode** (it's at the very bottom), turn it **On**, and tap **Restart**. After the restart, tap **Turn On** and enter your passcode.
   - If **Developer Mode** isn't in the list, do step B4 once. The option appears after Xcode first talks to the phone.

### B4. Install
1. At the top of the Xcode window, set the scheme to **MacRemote** and the device to **your iPhone's name** (not a simulator).
2. Press **⌘R**, or click the ▶︎ button. The first build takes a minute or two.
3. If Xcode says *"Could not launch… untrusted developer"*: on the iPhone, go to **Settings › General › VPN & Device Management**, tap your Apple ID under *Developer App*, and tap **Trust**. Then press **⌘R** again.
4. The app opens on the iPhone. When it asks to **find devices on your local network**, tap **Allow**.

> **Free Apple ID limit:** the app stops opening after **7 days**. To fix it, plug the phone in and press **⌘R** again. Your pairing is kept.

---

> **Without Xcode:** each release also has an unsigned `MacRemote-x.y.z.ipa`. Install it with [Sideloadly](https://sideloadly.io) or [AltStore](https://altstore.io), which sign it with your own Apple ID. The same 7-day limit applies; reinstall to renew it.

## Part C — Pair the iPhone with the Mac (one time)
1. Make sure MacRemote Host is running (the remote icon is in the menu bar) and both devices are on the same Wi-Fi.
2. On the iPhone, open MacRemote and tap the **Macs** tab. Your Mac appears under **Nearby**.
3. Tap your Mac's name. A **6-digit code** appears on the iPhone, and a **Pair** window with the same code pops up on the Mac.
4. Check the two codes match. Tap **Codes Match** on the iPhone, then click **Pair** on the Mac.
5. Done. The app switches to the **Media** tab. From now on it reconnects by itself whenever you open it.

**Optional:** under **Macs › This iPhone › Name**, rename the phone. iOS only tells apps "iPhone". The Mac lists the phone under **Trusted Devices**, and you can remove it there at any time.

---

## Trackpad gestures
The Trackpad tab on the iPhone and Android apps works like a MacBook trackpad:

| On the phone | On the Mac |
|---|---|
| Tap / double-tap | Click / double-click |
| Two-finger tap | Right-click |
| Two fingers up/down/sideways | Scroll, with momentum |
| Pinch / spread two fingers | Zoom out / in (⌘− / ⌘=) |
| Two-finger fast swipe right / left | Back / Forward (turn off in Macs › Swipe Between Pages) |
| Three-finger tap | Look Up, like a force click (⌃⌘D) |
| Three or four fingers up | Mission Control |
| Three or four fingers down | App Exposé |
| Three or four fingers left / right | Switch Spaces and full-screen apps |
| Spread four fingers | Show Desktop |
| Touch and hold, then move | Drag |

System gestures use the Mac's keyboard shortcuts. If one does nothing, check it's turned on in System Settings › Keyboard › Keyboard Shortcuts › Mission Control.

## Troubleshooting
| Problem | Fix |
|---|---|
| The Mac doesn't appear in the **Macs** tab | Check both devices are on the same Wi-Fi and the menu-bar icon is there. On the iPhone, check **Settings › Privacy & Security › Local Network › MacRemote** is on. Some guest or office networks block device discovery; try a home network or a personal hotspot. |
| Buttons work but nothing happens on the Mac | Accessibility isn't really granted. Redo step **A2**, including removing the app with **−** and adding it again. |
| YouTube doesn't show on the Media tab | Do step **A4** for your browser. The YouTube video must be open in a tab; any window works. |
| "Pairing is turned off on this Mac" | In the menu bar, turn on **Allow New Phones to Pair**. |
| "This Mac doesn't trust this iPhone anymore" | The phone was removed on the Mac. Tap the Mac again on the iPhone to pair again. |
| The app won't open on the iPhone after a week | This is the free Apple ID limit. Plug the phone in and press **⌘R** in Xcode. |

## Building the Mac app from source
1. In Xcode, select the **MacRemoteHost** target, open **Signing & Capabilities**, and set **Team** to your Personal Team.
   A stable signing identity lets macOS remember the Accessibility permission between builds.
2. Choose the **MacRemoteHost** scheme and **My Mac**, then press **⌘R**.

To run the package tests: `cd Packages/MacRemoteKit && swift test`.
If you edit `project.yml`, regenerate the project with `brew install xcodegen && xcodegen generate`.

## Android
The Android app does everything the iPhone app does, and it works with the same Mac app.

1. Set up the Mac first (**Part A**).
2. On the phone, open [Releases](https://github.com/Eeman1113/MacRemote/releases) and download the newest `MacRemote-x.y.z.apk`.
3. Open the downloaded file. If Android asks, allow your browser or Files app to **install unknown apps**, then tap **Install**.
   If Play Protect warns that the app is unknown, tap **More details › Install anyway**. The app isn't on the Play Store.
4. Open **MacRemote**, go to the **Macs** tab, and pair as in **Part C**: tap your Mac, check the 6-digit code matches on both screens, tap **Codes Match** on the phone, and click **Pair** on the Mac.

The phone and the Mac must be on the same Wi-Fi network. Unlike the iPhone build, the APK doesn't expire after 7 days.

**Build it yourself:** you need JDK 17 and the Android SDK (API 36). Run `cd Apps/Android && ./gradlew assembleRelease`.
Without a `keystore.properties` file, the release build is signed with your debug key.
The protocol code lives in `app/src/main/java/com/eeman1113/macremote/protocol` and mirrors `Packages/MacRemoteKit` byte for byte.
`InteropTest` pairs with the Swift `ServerHandshake` over TCP and checks every command.

## Security design
- **Pairing:** X25519 with a commit-then-reveal step and a 6-digit short authentication string that both users confirm. A man-in-the-middle attacker has a 1-in-10⁶ chance per attempt. Neither device trusts the other until both users confirm.
- **Sessions:** mutual HMAC challenge-response on the 32-byte pairing key, then HKDF per-direction keys with ChaCha20-Poly1305 and implicit counters. Replayed, reordered or tampered frames close the session.
- **Storage:** keys stay in the Keychain on each device (`ThisDeviceOnly`, not synced).
- **What the host accepts:** it validates every command, checks key codes against an allowlist, and launches only apps on an allowlist. It never runs shell commands from the phone. Command IDs are de-duplicated.

## Known limitations
- Now-playing info and seeking work with **Music**, **Spotify**, and YouTube in **Safari** or **Chrome**. Browser playback metadata requires Automation access and JavaScript from Apple Events enabled. Play/pause/next use system media keys, so they work with any player.
- Brightness uses the hardware brightness keys. It's best-effort and usually doesn't work on external displays.
- **Not built yet:** Bluetooth LE fallback, and same-Apple-Account discovery through CloudKit. CloudKit needs a paid developer team. `AccountDeviceRegistry` is the seam for it.

MIT License.
