<div align="center">

<img src="docs/assets/icon-256.png" width="112" height="112" alt="MacRemote app icon" />

# MacRemote

### Remotely control your Mac from anywhere in your room.

Turn your **iPhone** or **Android** phone into a **trackpad with MacBook gestures**, a **keyboard**, a **media remote** and a **live view of your Mac's screen** (new: **Window**).<br />
**Free and open source.** No account, no ads, no subscription, no cloud. It stays on your Wi-Fi.

<br />

<a href="https://github.com/Eeman1113/MacRemote/releases/latest/download/MacRemoteHost.dmg"><img src="https://img.shields.io/badge/Download_for_Mac-0A84FF?style=for-the-badge&logo=apple&logoColor=white" alt="Download MacRemote Host for Mac" height="36" /></a>
&nbsp;
<a href="https://github.com/Eeman1113/MacRemote/releases/latest/download/MacRemote.apk"><img src="https://img.shields.io/badge/Download_Android_APK-3DDC84?style=for-the-badge&logo=android&logoColor=white" alt="Download MacRemote for Android (APK)" height="36" /></a>
&nbsp;
<a href="#part-b-put-the-app-on-your-iphone"><img src="https://img.shields.io/badge/Install_on_iPhone-1f1f1f?style=for-the-badge&logo=apple&logoColor=white" alt="Install MacRemote on iPhone" height="36" /></a>

<br />

[![Latest release](https://img.shields.io/github/v/release/Eeman1113/MacRemote?style=flat-square&label=release&color=0A84FF)](https://github.com/Eeman1113/MacRemote/releases/latest)
[![Downloads](https://img.shields.io/github/downloads/Eeman1113/MacRemote/total?style=flat-square&color=0A84FF)](https://github.com/Eeman1113/MacRemote/releases)
[![Stars](https://img.shields.io/github/stars/Eeman1113/MacRemote?style=flat-square&color=0A84FF)](https://github.com/Eeman1113/MacRemote/stargazers)
[![macOS 15+](https://img.shields.io/badge/macOS-15%2B_Intel_%26_Apple_Silicon-1f1f1f?style=flat-square&logo=apple)](#what-you-need)
[![iOS 26.1+](https://img.shields.io/badge/iOS-26.1%2B-1f1f1f?style=flat-square&logo=apple)](#part-b-put-the-app-on-your-iphone)
[![Android 8+](https://img.shields.io/badge/Android-8%2B-1f1f1f?style=flat-square&logo=android)](#android)
[![MIT License](https://img.shields.io/badge/license-MIT-1f1f1f?style=flat-square)](LICENSE)

[Website](https://eeman1113.github.io/MacRemote/) · [Download](https://github.com/Eeman1113/MacRemote/releases/latest) · [Setup guide](#part-a-set-up-the-mac) · [Window](#window-see-your-macs-screen-on-your-phone) · [Gestures](#trackpad-gestures) · [FAQ](#faq) · [Discussions](https://github.com/Eeman1113/MacRemote/discussions)

<br />

<img src="docs/assets/hero.jpg" width="900" alt="MacRemote on iPhone: Controls, Keyboard, Media (now playing with artwork), Trackpad and Macs tabs, controlling a MacBook Pro over Wi-Fi" />

</div>

<br />

Lying in bed with a movie on your MacBook? Laptop plugged into the TV across the room? Giving a talk from your Mac? MacRemote puts your Mac's trackpad, keyboard and play button on the phone in your hand, and with **Window** you can see the Mac's screen too.

## Features

- 🖥 **Window (new in 0.5.0): your Mac's screen, live on your phone.** Pinch to zoom into small text, pan, switch between displays, and tap to click exactly where you tap. It streams over your local network only, end-to-end encrypted, and nothing is recorded. [How Window works](#window-see-your-macs-screen-on-your-phone)
- 🖐 **Trackpad with real MacBook gestures:** tap to click, two-finger right-click and scroll with momentum, pinch to zoom, swipe between pages, three-finger Mission Control, App Exposé and switching Spaces, Look Up, and drag. [All gestures](#trackpad-gestures)
- 🎵 **Media remote with now playing:** title, artwork and a seek bar for **Spotify**, **Apple Music** and **YouTube** in Safari or Chrome. Play/pause/next work with any app.
- ⌨️ **Keyboard:** type straight into the Mac's focused app, with ⌘ ⌥ ⌃ ⇧, arrows and one-tap shortcuts (copy, paste, undo, Spotlight, switch app). A preview with a blinking cursor shows what you've typed; **Clear** empties it (only on the phone).
- 📤 **Send to Mac (Android):** share photos, videos and any files to the Mac; they land in Downloads › MacDrop. [Details](#send-photos-to-your-mac)
- 🔊 **Controls:** volume, mute, brightness, lock, sleep, display off, and launch or switch apps. Touch and hold an app for more: pick a Chrome or Safari tab, open a new tab, window or incognito window, hide or quit. [Details](#app-menus-in-controls)
- 📱 **iPhone and Android:** both pair with the same free Mac menu-bar app. Use several phones or several Macs.
- 🔒 **Private by design:** local network only (Bonjour), pairing with a 6-digit code, end-to-end encryption (X25519 + ChaCha20-Poly1305). No account, no server, no analytics.
- 📶 **Keeps AirDrop working:** the **Connection** setting (iPhone and Mac) uses your Wi-Fi network first and only falls back to a direct Wi-Fi link when it has to. [Details](#connection-setting-and-airdrop)
- 🔁 **Reconnects by itself** whenever you open the app.
- 💻 **Any Mac on macOS 15 Sequoia or newer**, Intel or Apple Silicon, with Liquid Glass on macOS 26.

## Quick start
1. **Mac:** download [`MacRemoteHost.dmg`](https://github.com/Eeman1113/MacRemote/releases/latest/download/MacRemoteHost.dmg), drag it to Applications, right-click › **Open**, and allow **Accessibility** ([details](#part-a-set-up-the-mac)). Window also needs **Screen Recording**, which the Mac asks for the first time you open Window.
2. **Phone:** on **Android**, install [`MacRemote.apk`](https://github.com/Eeman1113/MacRemote/releases/latest/download/MacRemote.apk) ([details](#android)). **Upgrading from an earlier APK? Uninstall the old app once first**: 0.5.0 is signed with a new key. On **iPhone**, build it free with Xcode ([details](#part-b-put-the-app-on-your-iphone)) or sideload [`MacRemote.ipa`](https://github.com/Eeman1113/MacRemote/releases/latest/download/MacRemote.ipa).
3. **Pair:** open the app, tap **Choose a Mac**, tap your Mac, and check the 6-digit code matches on both screens. That's it. From then on it connects automatically.

## Screenshots
| Media | Trackpad | Keyboard | Controls | Macs |
|:---:|:---:|:---:|:---:|:---:|
| <img src="docs/assets/screenshots/media.jpg" width="160" alt="Media tab: now playing with artwork, seek bar, play/pause and volume" /> | <img src="docs/assets/screenshots/trackpad.jpg" width="160" alt="Trackpad tab with MacBook gesture hints and left/right click buttons" /> | <img src="docs/assets/screenshots/keyboard.jpg" width="160" alt="Keyboard tab with modifier keys, arrows and shortcuts" /> | <img src="docs/assets/screenshots/controls.jpg" width="160" alt="Controls tab: volume, brightness, lock, sleep and app launcher" /> | <img src="docs/assets/screenshots/macs.jpg" width="160" alt="Macs tab: paired Mac, nearby Macs and trackpad settings" /> |

## Window: see your Mac's screen on your phone
<img src="docs/assets/window/window-hero.jpg" width="900" alt="MacRemote Window tab on an iPhone showing the Mac's desktop live, with the LIVE quality badge, the display picker and the View and Control switch" />

**Window** is a tab on iPhone and Android that shows the Mac's screen live, so you can check what's on it from the couch, read a page across the room, or click something without walking over.

- **Zoom into small text:** pinch to zoom and pan, double-tap to zoom in or out, and tap **Fit to Screen** to see everything again. When you zoom in, the Mac switches the stream to the display's native pixels, so small text is really there instead of being blown up from a smaller picture.
- **View or Control:** in **View** mode your fingers only zoom and pan. In **Control** mode a tap clicks exactly where you tap, touch and hold right-clicks, dragging moves the pointer, and two fingers still pan and zoom. Window also has its own **Trackpad** and **Keyboard** panels.
- **Every display:** if the Mac has more than one display, pick which one to show from the display menu in the top bar.
- **Full screen and landscape:** turn the phone sideways or go full screen for a bigger picture.
- **Screen above the trackpad:** go from Window to the **Trackpad** tab and it shows the live screen above a smaller trackpad, so you can watch the pointer while you move it. The button next to the Mac's name at the top turns the screen on or off.
- **Adapts to your Wi-Fi:** the Mac encodes H.264 with VideoToolbox (hardware where the Mac has it) and the phone decodes it in hardware. Resolution, frame rate (up to 30 fps) and bitrate follow the network and recover gradually. When the screen stops changing, the Mac sends a sharper copy of the still image. If the network falls behind, frames are skipped instead of queued, so what you see stays current. The **LIVE** badge shows the quality; tap it for resolution, frame rate, bitrate and latency.

| Zoom into small text | Screen above the trackpad | Pick a display |
|:---:|:---:|:---:|
| <img src="docs/assets/window/window-zoom.jpg" width="260" alt="Window zoomed in on a Mac app, with small text sharp and readable on the iPhone" /> | <img src="docs/assets/window/window-split.jpg" width="260" alt="Trackpad tab in split view: the live Mac screen on top and a smaller trackpad below" /> | <img src="docs/assets/window/window-displays.jpg" width="260" alt="Window's display picker listing the Mac's built-in display and an external display with their resolutions" /> |

**Privacy.** Window uses the same pairing and end-to-end encryption as everything else in MacRemote. The video goes straight from the Mac to your phone over your local network. There's no cloud, and nothing is recorded or saved on either device. The Mac only captures the screen while Window (or the Trackpad tab's screen view) is open on a paired phone, and it stops a few seconds after you leave it, when the phone disconnects, or when the Mac goes to sleep (it resumes when the Mac wakes). While someone is viewing, the menu-bar icon turns into an **eye**, the menu shows which phone is watching and has a **Stop** button, and macOS shows its own screen-recording indicator.

**Permission.** Window needs the macOS **Screen & System Audio Recording** permission for MacRemote Host. It's separate from Accessibility, only Window uses it, and the Mac asks for it the first time you open Window. See [A5](#a5-optional-allow-screen-recording-for-window). Window also needs MacRemote Host 0.5.0 or newer on the Mac.

## Send photos to your Mac
Send photos, videos and any other files (PDFs, documents, zips, audio, APKs) from your Android phone to the paired Mac, like AirDrop but over MacRemote's encrypted connection.

- **From any app:** tap **Share**, then **MacRemote** (Photos, Gallery, Files and most other apps). If the phone isn't connected, MacRemote connects to your last Mac and sends as soon as it's ready.
- **From MacRemote:** open **Controls** › **Send to Mac** and pick **Photos & Videos** or **Files**.
- **Where they go:** a single file is saved in **Downloads › MacDrop** on the Mac. Several files sent together go into their own folder inside MacDrop, named after the phone and the time (for example `Pixel 9 2026-12-29 at 17.05`).
- **On the Mac:** a quiet notification says what arrived ("Received 12 photos from Pixel 9"); click it to show the files in Finder. The menu bar menu lists **Recent Files**, and **Settings… › General › Receive Files from Phones** turns receiving off.
- **Limits:** up to 100 files at a time and 500 MB per file. File names are cleaned up (no folders, hidden names or odd characters), nothing is ever overwritten (a second `photo.jpg` becomes `photo (2).jpg`), and every file is checked with SHA-256 before it appears. Received files are marked as downloaded, so macOS checks any app or script before it opens.
- **Needs** MacRemote Host 0.6.0 or newer. With an older Mac app, the phone says "Update MacRemote Host on your Mac to receive files" and everything else keeps working. The first time a file arrives, macOS may ask whether MacRemote Host can access your Downloads folder: click **OK**. The iPhone app can't send files yet.

## App menus in Controls
In **Controls › Apps**, tap an app to open or switch to it. **Touch and hold** it for a menu the Mac builds for that app:

- **Chrome, Brave, Edge, Vivaldi, Chromium and Safari:** your open tabs, grouped by window, with the current one checked (up to 50). Tap a tab to bring its window to the front and select it. Below the tabs: **New Tab**, **New Window** and the browser's own private window (**New Incognito Window** in Chrome, **New InPrivate Window** in Edge, **New Private Window** in Safari, Brave and Vivaldi). Arc gets New Tab, New Window and New Private Window.
- **Any other running app:** **Switch To**, **New Window**, **Hide** and **Quit**. Quit asks you to confirm on the phone, and it's a normal quit, so the app can still ask about unsaved work. Nothing is ever force-quit.
- **Apps that aren't running** (on your launch list): **Open**.

Listing tabs uses the same **Automation** permission as YouTube now playing. The first time, macOS asks whether MacRemote Host may control the browser: click **OK**. If you said no, the menu says so and still offers everything except the tabs; turn it back on in System Settings › Privacy & Security › Automation › MacRemote Host. Safari's private window and Arc's actions press the app's keyboard shortcut, which needs **Accessibility**, like the keyboard.

Needs MacRemote Host 0.6.1 or newer. With an older Mac app, touch and hold does nothing new and tapping works as before. The phone only ever sends the app and the ID of a menu entry the Mac gave it; the Mac checks both again and never runs anything the phone sends as a script.

## How it compares
Prices are at the time of writing and may change.

| | **MacRemote** | Remote Mouse | Unified Remote | KDE Connect |
|---|---|---|---|---|
| Price | **Free, everything included** | Free with ads; Pro is a subscription | Free tier; Full version is paid | Free |
| Open source | **Yes (MIT)** | No | No | Yes |
| Ads | **None** | In the free version | None | None |
| iPhone and Android | **Yes** | Yes | Yes | Yes |
| Built for macOS | **Yes, a native menu-bar app** | Cross-platform | Windows first | Linux first |
| Account or cloud | **None** | None | None | None |

MacRemote's focus is the Mac: MacBook trackpad gestures (Mission Control, App Exposé, Spaces, pinch zoom), now playing with artwork for Spotify, Music and YouTube, a live, zoomable view of the Mac's screen (Window), and pairing with a 6-digit code over an end-to-end encrypted connection. It works on your local network only; it isn't an internet remote desktop.

---

## What you need
- A Mac running **macOS 15 (Sequoia) or newer**, Intel or Apple Silicon. On macOS 15 it uses standard macOS styling; the Liquid Glass look needs macOS 26.
- An iPhone running **iOS 26.1 or newer**, plus a USB cable
- **Xcode 26 or newer** on the Mac (free from the Mac App Store), needed to put the app on your iPhone
- A free **Apple ID**
- The iPhone and the Mac on the **same Wi-Fi network** (or nearby, using the direct Wi-Fi fallback; see [Connection setting](#connection-setting-and-airdrop))

There are two apps: **MacRemote Host** runs on the Mac, and **MacRemote** runs on the iPhone. Set up the Mac first.

---

## Part A: Set up the Mac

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

### A5. (Optional) Allow Screen Recording for Window
Only needed for **Window**, the live view of the Mac's screen. Everything else works without it.
1. The first time you open Window on the phone, the Mac's menu shows **"Screen Recording needed for Window"**. Click **Open Screen Recording Settings**. (You can also do it ahead of time: **Settings… › General › Permissions › Screen Recording › Allow…**.)
2. In System Settings › Privacy & Security › **Screen & System Audio Recording**, turn on **MacRemote Host**. If macOS asks you to quit and reopen the app, do that.
3. On the phone, tap **Try Again** in Window.

While a phone is viewing the screen, the menu-bar icon turns into an **eye** and the menu shows **Screen visible on** and the phone's name, with a **Stop** button. macOS also shows its own screen-recording indicator. Newer versions of macOS may ask you from time to time to confirm that MacRemote Host can still record the screen; that's macOS, and you can allow it or turn it off in the same settings page.

---

## Part B: Put the app on your iPhone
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

## Part C: Pair the iPhone with the Mac (one time)
1. Make sure MacRemote Host is running (the remote icon is in the menu bar) and both devices are on the same Wi-Fi.
2. On the iPhone, open MacRemote and tap **Choose a Mac** (later, tap the Mac's name at the top of any screen). The **Macs** screen opens and your Mac appears under **Nearby**.
3. Tap your Mac's name. A **6-digit code** appears on the iPhone, and a **Pair** window with the same code pops up on the Mac.
4. Check the two codes match. Tap **Codes Match** on the iPhone, then click **Pair** on the Mac.
5. Done. The Macs screen closes and you're connected. From now on it reconnects by itself whenever you open it.

**Optional:** under **Macs › This iPhone › Name**, rename the phone. iOS only tells apps "iPhone". The Mac lists the phone under **Trusted Devices**, and you can remove it there at any time.

To switch Macs, change settings or see the trackpad gesture list later, tap the Mac's name at the top of any screen. It opens the **Macs** screen as a sheet.

### Connection setting and AirDrop
iPhones and Macs can reach each other two ways: over your **Wi-Fi network**, or over a **direct Wi-Fi** link between the two devices (the same link AirDrop, Sidecar and Universal Control use). Earlier versions of MacRemote always kept the direct link open, which could make AirDrop unreliable while MacRemote was running. Since 0.5.0 you choose, on the iPhone under **Macs › Connection** and on the Mac under **Settings… › General › Connection**:

| Setting | What it does |
|---|---|
| **Automatic** (default) | Uses your Wi-Fi network first. If the Mac isn't found there within about 4 seconds, it also tries direct Wi-Fi, and it moves back to your Wi-Fi network when it can. AirDrop keeps working at home. |
| **Wi-Fi Only** | Never uses direct Wi-Fi. Both devices must be on the same Wi-Fi network. Best for AirDrop. |
| **Direct Wi-Fi** | Always allows the direct link, even with no network around. Can make AirDrop unreliable. |

The iPhone's Macs screen shows **Connected Over: Wi-Fi Network** or **Direct Wi-Fi**. The Android app always connects over your Wi-Fi network, so it has no Connection setting.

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
| The Mac doesn't appear in **Macs** | Check both devices are on the same Wi-Fi and the menu-bar icon is there. On the iPhone, check **Settings › Privacy & Security › Local Network › MacRemote** is on. Some guest or office networks block device discovery; try a home network or a personal hotspot. On iPhone, the **Automatic** connection setting also tries direct Wi-Fi after about 4 seconds; make sure the Mac's Connection setting isn't **Wi-Fi Only** if you rely on that. |
| Buttons work but nothing happens on the Mac | Accessibility isn't really granted. Redo step **A2**, including removing the app with **−** and adding it again. |
| YouTube doesn't show on the Media tab | Do step **A4** for your browser. The YouTube video must be open in a tab; any window works. |
| "Pairing is turned off on this Mac" | In the menu bar, turn on **Allow New Phones to Pair**. |
| "This Mac doesn't trust this iPhone anymore" | The phone was removed on the Mac. Tap the Mac again on the iPhone to pair again. |
| Window says **Allow Screen Recording on your Mac** | Do step **A5**, then tap **Try Again**. If it still fails after updating the Mac app, remove MacRemote Host from the Screen & System Audio Recording list with **−** and add it again. |
| Window says **Update MacRemote Host** | Window needs MacRemote Host 0.5.0 or newer. Install the newest [`MacRemoteHost.dmg`](https://github.com/Eeman1113/MacRemote/releases/latest/download/MacRemoteHost.dmg). |
| Window is blurry, slow or jumpy | The stream adapts to your Wi-Fi, so a busy or distant network means a softer, lower-frame-rate picture. Tap the **LIVE** badge to see the bitrate and latency. Move closer to the router, or use a 5 GHz network. Zooming in sharpens text, and a still screen sharpens by itself after a moment. |
| Window says **Stopped on your Mac** | Someone clicked **Stop** in the Mac's menu. Tap **Resume** on the phone to start viewing again. |
| AirDrop is unreliable while MacRemote is open | Update both apps to 0.5.0 and keep **Connection** on **Automatic** or **Wi-Fi Only** on the iPhone and the Mac. See [Connection setting](#connection-setting-and-airdrop). |
| Android won't install the 0.5.0 APK ("App not installed" or a conflict) | 0.5.0 is signed with a new key. Uninstall the old MacRemote once, then install the new APK and pair again. Later updates install normally. |
| The app won't open on the iPhone after a week | This is the free Apple ID limit. Plug the phone in and press **⌘R** in Xcode. |

## Building the Mac app from source
1. In Xcode, select the **MacRemoteHost** target, open **Signing & Capabilities**, and set **Team** to your Personal Team.
   A stable signing identity lets macOS remember the Accessibility permission between builds.
2. Choose the **MacRemoteHost** scheme and **My Mac**, then press **⌘R**.

To run the package tests: `cd Packages/MacRemoteKit && swift test`.
If you edit `project.yml`, regenerate the project with `brew install xcodegen && xcodegen generate`.

## Android
The Android app has the same Media, Trackpad, Keyboard, Controls and Window features as the iPhone app, and it works with the same Mac app. (It always connects over your Wi-Fi network, so it has no Connection setting.)

> **Upgrading to 0.5.0 from an older APK? Uninstall the old app once first.** The 0.5.0 APK is signed with a new signing key, and Android won't install an app over one signed with a different key. Uninstall MacRemote, install the new APK, and pair with your Mac again. Updates after 0.5.0 install over it normally.

1. Set up the Mac first (**Part A**).
2. On the phone, open [Releases](https://github.com/Eeman1113/MacRemote/releases) and download the newest `MacRemote-x.y.z.apk`.
3. Open the downloaded file. If Android asks, allow your browser or Files app to **install unknown apps**, then tap **Install**.
   If Play Protect warns that the app is unknown, tap **More details › Install anyway**. The app isn't on the Play Store.
4. Open **MacRemote**, go to the **Macs** tab, and pair as in **Part C**: tap your Mac, check the 6-digit code matches on both screens, tap **Codes Match** on the phone, and click **Pair** on the Mac.

The phone and the Mac must be on the same Wi-Fi network. Unlike the iPhone build, the APK doesn't expire after 7 days.

**Get updates automatically:** add MacRemote to [Obtainium](https://github.com/ImranR98/Obtainium) with [this link](http://apps.obtainium.imranr.dev/redirect.html?r=obtainium://add/https://github.com/Eeman1113/MacRemote). It installs each new APK from GitHub Releases.

**Build it yourself:** you need JDK 17 and the Android SDK (API 36). Run `cd Apps/Android && ./gradlew assembleRelease`.
Without a `keystore.properties` file, the release build is signed with your debug key.
The protocol code lives in `app/src/main/java/com/eeman1113/macremote/protocol` and mirrors `Packages/MacRemoteKit` byte for byte.
`InteropTest` pairs with the Swift `ServerHandshake` over TCP and checks every command.

## FAQ

**Can I control my Mac from my iPhone for free?**
Yes. MacRemote is free and open source. Install the MacRemote Host menu-bar app on your Mac and the MacRemote app on your iPhone, pair them once with a 6-digit code, and you get a trackpad, keyboard and media remote.

**Can I use my Android phone as a trackpad or keyboard for my Mac?**
Yes. Install the [Android APK](https://github.com/Eeman1113/MacRemote/releases/latest/download/MacRemote.apk). It has the same Trackpad, Keyboard, Media and Controls tabs as the iPhone app and pairs with the same Mac app.

**Is MacRemote a free alternative to Remote Mouse or Unified Remote?**
Yes. It does the same job (phone as mouse, trackpad, keyboard and media remote) with no ads, no subscription and no paid tier, and it adds MacBook-style gestures such as Mission Control and switching Spaces.

**Does it need the internet?**
No. The phone and the Mac talk directly over your local network. Nothing goes through a server, and there's no account. That includes Window: the screen video never leaves your local network. It also means MacRemote doesn't work from another building or over mobile data.

**Can I see my Mac's screen on my iPhone or Android phone?**
Yes, with the **Window** tab (MacRemote 0.5.0 or newer on the phone and the Mac). It shows the Mac's screen live, and you can pinch to zoom into small text, switch displays, and switch to **Control** to click where you tap. The Mac needs the Screen & System Audio Recording permission for MacRemote Host. See [Window](#window-see-your-macs-screen-on-your-phone).

**Is my screen recorded or saved anywhere?**
No. Window sends a live video stream from the Mac to your paired phone, end-to-end encrypted, over your local network. Nothing is written to disk on the Mac or the phone, and nothing goes to a server. The Mac only captures while Window (or the Trackpad tab's screen view) is open, stops a few seconds after you leave it, shows an eye in the menu bar while someone is viewing, and has a **Stop** button in its menu.

**How do I switch between displays?**
If your Mac has more than one display, Window shows a display menu in its top bar. Tap it and pick the display you want. The same list is in Window's **⋯** menu.

**Does MacRemote break AirDrop?**
Not anymore. Versions before 0.5.0 always kept a direct Wi-Fi link open, the same link AirDrop uses, which could make AirDrop unreliable. Since 0.5.0 the iPhone and the Mac use your Wi-Fi network first and only fall back to direct Wi-Fi when they can't find each other. You can also pick **Wi-Fi Only**. See [Connection setting](#connection-setting-and-airdrop).

**Is this a remote desktop app?**
Partly. Window lets you see the Mac's screen and click on it, but only on your local network, and it's built for a phone in your hand: zooming into text and quick clicks, not long sessions from somewhere else. There's no audio streaming.

**Does it work on Intel Macs and macOS Sequoia?**
Yes. The Mac app is a universal build for Intel and Apple Silicon and runs on macOS 15 Sequoia or newer. There's also an Intel-only DMG.

**Can I control YouTube, Spotify or the volume on my Mac from my phone?**
Yes. The Media tab shows what's playing in Spotify, Apple Music, or YouTube in Safari or Chrome, with artwork and a seek bar. The Controls tab sets volume and brightness.

**Is it safe?**
Pairing needs you to confirm the same 6-digit code on both screens, and every session is end-to-end encrypted. The Mac only accepts a fixed set of commands: it never runs shell commands, and it launches only apps you allow. See [Security design](#security-design).

**Why isn't it on the App Store or Play Store?**
Not yet. For now, get the Mac and Android apps from [Releases](https://github.com/Eeman1113/MacRemote/releases). On iPhone, build it with a free Apple ID in Xcode or sideload the `.ipa`. Star the repo to hear when store versions arrive.

## Contributing
Bug reports, ideas and pull requests are welcome. Start with [CONTRIBUTING.md](CONTRIBUTING.md), look for [good first issues](https://github.com/Eeman1113/MacRemote/labels/good%20first%20issue), or say hi in [Discussions](https://github.com/Eeman1113/MacRemote/discussions).

**If MacRemote is useful to you, please ⭐ star the repo.** It helps other people find it.

## Security design
- **Pairing:** X25519 with a commit-then-reveal step and a 6-digit short authentication string that both users confirm. A man-in-the-middle attacker has a 1-in-10⁶ chance per attempt. Neither device trusts the other until both users confirm.
- **Sessions:** mutual HMAC challenge-response on the 32-byte pairing key, then HKDF per-direction keys with ChaCha20-Poly1305 and implicit counters. Replayed, reordered or tampered frames close the session.
- **Storage:** keys stay in the Keychain on each device (`ThisDeviceOnly`, not synced).
- **Window:** screen video travels as binary frames inside the same authenticated, encrypted session as every other command. The host only captures while a paired phone has Window open, stops when it closes or disconnects, never writes frames to disk, and shows who is viewing in the menu bar with a **Stop** button.
- **Send to Mac:** files travel as chunks inside the same encrypted session, only from paired phones. The host never uses a path from the phone: it sanitizes the name, writes to a private temporary file, checks the size and SHA-256, then moves it into Downloads › MacDrop without overwriting anything. Partial files are deleted on cancel, failure or disconnect. Files over 500 MB, batches over 100 files and more data than offered are refused.
- **What the host accepts:** it validates every command, checks key codes against an allowlist, and launches only apps on an allowlist. It never runs shell commands from the phone. Command IDs are de-duplicated.

## Known limitations
- Now-playing info and seeking work with **Music**, **Spotify**, and YouTube in **Safari** or **Chrome**. Browser playback metadata requires Automation access and JavaScript from Apple Events enabled. Play/pause/next use system media keys, so they work with any player.
- Brightness uses the hardware brightness keys. It's best-effort and usually doesn't work on external displays.
- **Window** works on your local network only, needs the Screen & System Audio Recording permission, and has no audio. Smoothness and latency depend on your Wi-Fi. Frame rate is up to 30 fps (lower when zoomed in or on a slow network), and on displays wider than 4096 pixels the zoomed-in detail is capped at 4096 pixels. It aims for readable text, not colour accuracy or HDR. macOS may ask you from time to time to re-confirm the screen recording permission.
- **Send to Mac** is Android to Mac only for now. Keep MacRemote open while it sends: Android may pause the app in the background, and an unfinished file then starts again when you reopen it.
- **Not built yet:** Bluetooth LE fallback, and same-Apple-Account discovery through CloudKit. CloudKit needs a paid developer team. `AccountDeviceRegistry` is the seam for it.

## License
MIT License. See [LICENSE](LICENSE).
