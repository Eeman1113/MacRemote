# MacRemote

A local-first iPhone remote for your Mac: media, trackpad, keyboard, system and app controls, with a Liquid Glass UI.
It doesn't use the cloud, an account or a subscription. Control traffic stays on your local network and is end-to-end encrypted.

| Part | What it does |
|---|---|
| **MacRemote Host** (macOS 26+) | A menu-bar app. It advertises itself over Bonjour, approves pairings, and posts media, pointer and keyboard events. |
| **MacRemote** (iOS 26.1+) | The remote. It has Media, Trackpad, Keyboard, Controls (volume, brightness, lock, sleep, apps) and Macs tabs. |
| **MacRemoteKit** | A shared Swift package with the wire protocol, pairing and session crypto, framing and the command router. It has 38 tests. |

## 1. Install the Mac app (DMG)
1. Download `MacRemoteHost-x.y.z.dmg` from [Releases](https://github.com/Eeman1113/MacRemote/releases).
2. Open it and drag **MacRemote Host** into **Applications**.
3. The app is ad-hoc signed and not notarized. On first launch, right-click it, choose **Open**, then click **Open** again. If macOS still blocks it, go to System Settings › Privacy & Security and click **Open Anyway**.
4. A remote icon appears in the menu bar. Click it and choose **Open Accessibility Settings**, then enable MacRemote Host. Media keys, the trackpad, the keyboard and lock all need this permission.
5. The first time track info is read, macOS asks for Automation access to Music, Spotify, Safari or Chrome. Allow it. For YouTube, enable JavaScript from Apple Events in the browser (Safari: Develop menu; Chrome: View › Developer).

## 2. Build and install the iPhone app (free Apple ID works)
Apple doesn't allow sideloading an iOS app without signing, so you build it yourself with Xcode:

1. Install **Xcode 26 or newer** from the Mac App Store, and open it once to install its components.
2. Clone the repo:
   ```sh
   git clone https://github.com/Eeman1113/MacRemote.git
   cd MacRemote
   open MacRemote.xcodeproj
   ```
   The project file is committed. If you change `project.yml`, regenerate it with `brew install xcodegen && xcodegen generate`.
3. In Xcode, go to **Settings › Accounts**, click **+**, and sign in with your Apple ID. A free account is enough.
4. In the project navigator, select **MacRemote**. Select the **MacRemote** target, open **Signing & Capabilities**, and pick your **Team**.
   - If Xcode says the bundle ID is taken, change `com.eeman1113.macremote` to something unique, for example `com.yourname.macremote`.
5. Connect your iPhone with a cable and tap **Trust** on the phone.
6. Turn on **Developer Mode** on the iPhone: Settings › Privacy & Security › Developer Mode › On. The phone restarts and asks you to confirm.
   (If you don't see the option, connect the phone to Xcode once and it will appear.)
7. In the Xcode toolbar, choose the **MacRemote** scheme and your iPhone as the destination, then press **⌘R**.
8. The first time, iOS blocks the app. On the iPhone, go to Settings › General › VPN & Device Management, tap your developer certificate, and tap **Trust**. Then run the app again.
9. When the app asks for **Local Network** access, allow it.
   > With a free Apple ID, the app expires after 7 days. Press ⌘R again to reinstall it.

## 3. Pair
1. Make sure the iPhone and the Mac are on the same Wi-Fi. Peer-to-peer AWDL also works.
2. In the iPhone app, open the **Macs** tab and tap your Mac.
3. Both screens show the same 6-digit code. Tap **Codes Match** on the iPhone and **Pair** on the Mac.
4. After that, the phone reconnects automatically. You can revoke a phone from the Mac's menu bar under Trusted iPhones.

## Building the Mac app from source
Open `MacRemote.xcodeproj`, choose the **MacRemoteHost** scheme, then **My Mac**, and press ⌘R. To run the package tests: `cd Packages/MacRemoteKit && swift test`.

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
