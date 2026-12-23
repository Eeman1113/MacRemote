# MacRemote launch kit

2026-12-21

The repo, website and search setup are done. Next is posting, which should come from your own accounts at the right time.

## Done already

Everything below is live as of 2026-12-21.

| Area | What changed |
| --- | --- |
| Repo page | New description with the tagline and "Remote Mouse / Unified Remote alternative"; 20 topics (remote-control, trackpad, remote-mouse, macos-app, android-app, swiftui, jetpack-compose and more); homepage set to the website; social preview image uploaded |
| README | Hero image, download buttons, badges, features, quick start, real screenshots, comparison table, FAQ written as real search questions, star request |
| Website | [eeman1113.github.io/MacRemote](https://eeman1113.github.io/MacRemote/): home page plus 4 guides (control Mac from iPhone, Android as Mac trackpad, Remote Mouse alternative, control YouTube and Spotify), structured data, sitemap, robots.txt open to AI crawlers, llms.txt |
| Google | Search Console property verified, sitemap submitted, homepage indexing requested (signed in as eeman@manuscripts.ai) |
| Downloads | Stable links that always point at the newest release: `MacRemoteHost.dmg`, `MacRemoteHost-Intel.dmg`, `MacRemote.apk`, `MacRemote.ipa`. The v0.3.3 notes now open with the pitch and hero image |
| Community | Discussions on, with a welcome post; CONTRIBUTING, Code of Conduct, SECURITY, CHANGELOG, issue and PR templates; 5 starter issues (3 good first issues) |
| Lists | Pull requests opened to [awesome-mac](https://github.com/jaywcjlove/awesome-mac/pull/6382) (121k stars), [open-source-mac-os-apps](https://github.com/serhii-londar/open-source-mac-os-apps/pull/3161) (52k), [open-source-ios-apps](https://github.com/dkhamsing/open-source-ios-apps/pull/2667) (54k), [open-source-android-apps](https://github.com/pcqpcq/open-source-android-apps/pull/677) (10.7k) |
| Android stores | Fastlane metadata in the repo for F-Droid, and an Obtainium link in the README |

## Launch order

Launch in the first full week of January, not this week. Holiday traffic on Hacker News and Reddit is thin, and each channel gives you only one first impression.

1. **Before launch:** record the 30-second demo video (section below), add it to the top of the README as a GIF, and answer any review comments on the list PRs.
2. **Show HN on 2027-01-05** (a Tuesday), posted between 8 and 9 am US Eastern (6:30–7:30 pm IST). Stay in the thread for the next 3 hours and answer every comment.
3. **r/macapps on 2027-01-06**, with the `[OS]` tag. Then post to r/SideProject the same day.
4. **Product Hunt on 2027-01-12**, once the README has the demo GIF and some first stars. Launch at 12:01 am Pacific.
5. **AlternativeTo** any time: list MacRemote as an alternative to Remote Mouse, Unified Remote and Mobile Mouse. Reviews take weeks, so submit early.
6. **YouTube:** send the release link to Mac YouTubers who cover free utilities. Sill, a free Mac remote app, was covered within days, and those videos are what Google's AI answers cite.

Rules to keep: never ask friends to upvote, say that you're the developer, and post to each channel once.

## Show HN

**Title** (under 80 characters):

```
Show HN: MacRemote – Open-source iPhone/Android trackpad and remote for your Mac
```

**URL:** https://github.com/Eeman1113/MacRemote

**First comment** (post it yourself right after submitting):

```
Hi HN, I made MacRemote because I watch a lot of things on my MacBook from across the room, and every phone-as-mouse app I tried was either ad-supported, a subscription, or didn't feel like a Mac trackpad.

It has two parts: a small menu-bar app on the Mac, and an app for iPhone or Android. They find each other over Bonjour on your Wi-Fi. No account, no server, nothing leaves your network.

What it does:
- Trackpad with MacBook gestures: two-finger scroll with momentum, pinch to zoom, three fingers for Mission Control / App Exposé / switching Spaces, three-finger tap for Look Up
- Media tab with now playing (artwork, seek) for Spotify, Music and YouTube in Safari/Chrome
- Keyboard with modifiers and shortcuts, plus volume, brightness, lock and sleep

Security, since it injects input: pairing is X25519 with commit-then-reveal and a 6-digit code you confirm on both screens; sessions use HKDF-derived keys with ChaCha20-Poly1305. The Mac only accepts a fixed command set with key-code and app allowlists, and never runs shell commands.

The Android client re-implements the Swift wire protocol in Kotlin byte-for-byte, with an interop test that pairs against the Swift server over TCP.

Caveats: the Mac app isn't notarized yet (right-click > Open), and the iPhone app isn't on the App Store, so you build it free in Xcode or sideload the .ipa. Android is a normal APK.

I'd love feedback, especially on gestures that feel off compared to a real trackpad.
```

Replace the opening line with your real reason for building it. A true personal story does better than a polished one. If people ask how it was built, answer plainly. HN rewards straight answers about tools and trade-offs.

## Reddit

**r/macapps.** Check the sidebar rules on the day. Open-source posts take the `[OS]` tag, and developers can post once every 30 days.

Title:

```
[OS] MacRemote: free, open-source app to control your Mac from your iPhone or Android (MacBook trackpad gestures, media, keyboard)
```

Body:

```
I'm the developer. MacRemote turns your phone into a remote for your Mac: a trackpad with real MacBook gestures (Mission Control, Spaces, pinch to zoom), a keyboard, and a media tab that shows what's playing in Spotify, Music or YouTube with artwork and a seek bar.

- Free and MIT-licensed, no ads, no account, no subscription
- Local Wi-Fi only, paired with a 6-digit code, end-to-end encrypted
- Mac: menu-bar app, macOS 15+, Intel and Apple Silicon
- Android APK in Releases; iPhone via Xcode or a sideloaded .ipa (not on the App Store yet)

GitHub: https://github.com/Eeman1113/MacRemote
Website: https://eeman1113.github.io/MacRemote/

Happy to answer questions, and feature requests are welcome.
```

Attach the hero image (`docs/assets/hero.jpg`) or, better, the demo video.

**r/SideProject.** Use the same post, but lead with the story: why you built it, what was hardest (porting the encrypted protocol to Kotlin byte for byte, and getting macOS to respond to the system gestures), and what's next.

Skip r/androidapps (it bans self-promotion) and r/selfhosted (this isn't self-hosted software). Post on r/apple or r/MacOS only if their sidebar allows developer posts that day.

## Product Hunt, AlternativeTo and X

**Product Hunt**

- Name: MacRemote
- Tagline (60 characters max): `Remotely control your Mac from anywhere in your room`
- Topics: Mac, Productivity, Open Source, Android
- Gallery: `social-preview.png` first, then the five screenshots, then the demo video
- Maker comment: the Show HN first comment cut down to 4 short paragraphs, ending with a question ("Which gesture should I add next?")

**AlternativeTo** (alternativeto.net › Suggest new application). Use the same short description everywhere so AI answers repeat it consistently:

```
Free, open-source app that turns your iPhone or Android phone into a trackpad with MacBook gestures, a keyboard and a media remote for your Mac. Local Wi-Fi only, end-to-end encrypted, no account, no ads.
```

- Alternative to: Remote Mouse, Unified Remote, Mobile Mouse, Remote for Mac
- Tags: remote-control, trackpad, mouse, open-source, mac, android, iphone
- License: Open Source (MIT), Free

**X / Bluesky / Threads thread**

1. I made a free, open-source app that turns your phone into a Mac trackpad, with real MacBook gestures. 👇 [demo video]
2. Three fingers up for Mission Control, sideways to switch Spaces, pinch to zoom. Works on iPhone and Android.
3. Media tab: what's playing in Spotify, Music or YouTube, with artwork and a seek bar. Plus keyboard, volume, brightness, lock.
4. No account, no cloud, no ads. Paired with a 6-digit code and end-to-end encrypted over your Wi-Fi.
5. MIT licensed. Mac (Intel + Apple Silicon), Android APK, iPhone via Xcode: github.com/Eeman1113/MacRemote

## Window launch (0.5.0)

Window is a bigger story than the original launch: "see your Mac's screen on your phone, zoom into the text, tap to click". Post these after v0.5.0 is published and the images in `docs/assets/window/` are live. If the Show HN above hasn't gone out yet, lead with Window there instead of posting twice: HN and r/macapps each get one developer post, so use the drafts below *in place of* the earlier ones, not in addition.

Facts to stay inside (all true for 0.5.0): local network only; same pairing and encryption as the rest of the app; nothing recorded; capture only while Window is open, stops a few seconds after you leave; eye icon and Stop button on the Mac; Screen & System Audio Recording permission required; up to 30 fps; no audio; iPhone app still built in Xcode or sideloaded. Don't call it "remote desktop from anywhere", "4K 60 fps" or "zero latency".

### X / Bluesky / Threads

Single post (under 280 characters):

```
MacRemote 0.5.0 adds Window: your Mac's screen, live on your iPhone or Android. Pinch to zoom and the stream switches to native pixels, so small text is actually readable. Tap to click. Local network only, encrypted, nothing recorded. Free and open source.
github.com/Eeman1113/MacRemote
```

Attach `window-hero.jpg`, or a 15-second clip: pinch into a line of small text, switch to Control, tap a button on the Mac.

Optional follow-ups for a thread:

1. When you zoom in, the Mac re-encodes at the display's native resolution instead of upscaling a small stream. When the screen goes still, it sends a sharper copy.
2. On a slow network it skips frames instead of queueing them, so you always see the screen as it is now.
3. Privacy: same 6-digit pairing and ChaCha20-Poly1305 session as the rest of the app. The Mac's menu-bar icon turns into an eye while anyone is viewing, with a Stop button.
4. Also in 0.5.0: AirDrop works again while MacRemote is open. The app now uses your Wi-Fi first and only falls back to the direct Wi-Fi link AirDrop shares.

### Reddit: r/macapps

Title:

```
[OS] MacRemote 0.5.0: see your Mac's screen on your iPhone or Android, zoom into small text, tap to click (free, local, encrypted)
```

Body:

```
I'm the developer. MacRemote is a free, MIT-licensed app that turns your phone into a remote for your Mac (trackpad with MacBook gestures, keyboard, media controls). 0.5.0 adds Window: a live view of the Mac's screen.

What it does:
- Pinch to zoom, pan, double-tap, full screen, landscape
- When you zoom in, the Mac switches the stream to the display's native pixels, so small text is real detail, not an upscale
- View mode (just look) and Control mode (tap clicks where you tap, touch and hold right-clicks)
- Switch between displays; trackpad and keyboard panels built in
- Hardware H.264 (VideoToolbox on the Mac, hardware decoding on the phone); bitrate, frame rate and resolution adapt to your Wi-Fi

Privacy:
- Same pairing (6-digit code) and end-to-end encryption as the rest of the app
- Local network only, no cloud, nothing recorded
- The Mac only captures while Window is open; the menu-bar icon becomes an eye while someone is viewing, with a Stop button

Honest limits: local network only (not an internet remote desktop), up to 30 fps, no audio, needs the Screen Recording permission. The Mac app isn't notarized yet, and the iPhone app is built in Xcode or sideloaded (not on the App Store). Android is a normal APK; if you installed an earlier one, uninstall it once, because 0.5.0 is signed with a new key.

Also fixed: AirDrop was unreliable while MacRemote was open. It now uses your Wi-Fi network first and only falls back to direct Wi-Fi when needed.

GitHub: https://github.com/Eeman1113/MacRemote
Window guide: https://eeman1113.github.io/MacRemote/see-mac-screen-on-iphone/

Feedback welcome, especially on how readable text is on your displays.
```

Attach `window-hero.jpg` plus `window-zoom.jpg`, or the short clip.

### Show HN

**Title** (under 80 characters):

```
Show HN: MacRemote – see and control your Mac's screen from your phone, locally
```

**URL:** https://github.com/Eeman1113/MacRemote

**First comment:**

```
Hi HN. MacRemote started as a phone-as-trackpad app for my Mac (MacBook gestures, keyboard, now-playing controls). The new release adds Window: the Mac's screen, live on an iPhone or Android phone, on your local network.

A few things that were more interesting to build than I expected:

- Zoom-aware resolution. The overview only sends about as many pixels as the phone's viewer has. When you pinch past about 1.6x, the Mac switches the stream to the display's native pixels at a lower frame rate (with hysteresis so it doesn't flap), so small text is real detail rather than an upscale.
- Backpressure instead of buffering. The Mac caps frames and bytes in flight and skips capture frames when the phone falls behind, so the picture stays current rather than drifting seconds behind.
- Adaptation. Bitrate drops 25% on rising delay or backed-up frames and climbs 15% after calm periods; resolution steps down a ladder only after sustained congestion. When the screen goes still, it re-encodes the last frame at higher quality.
- Encoding is H.264 through VideoToolbox; decoding is hardware on the phone (VideoToolbox on iOS, MediaCodec on Android).

Security: the video is binary frames inside the same session as the control commands: X25519 pairing with a 6-digit code you confirm on both screens, then ChaCha20-Poly1305 with per-direction keys. Nothing leaves the LAN, nothing is recorded, capture only runs while the viewer is open, and the Mac's menu-bar icon turns into an eye with a Stop button while anyone watches.

Limits, to be upfront: LAN only (this is not an internet remote desktop), up to 30 fps, no audio, and it needs the macOS Screen Recording permission. The Mac app isn't notarized yet and the iPhone app isn't on the App Store (build with Xcode or sideload). Android is a plain APK.

One unrelated fix that might be useful to others: always keeping the AWDL (peer-to-peer Wi-Fi) path open made AirDrop unreliable. It's now opt-in, with an automatic fallback only when the Mac isn't found on the network within a few seconds.

Happy to answer questions about the streaming pipeline or the protocol.
```

Edit the first line to your own words before posting.

## Demo video

The one asset still missing is a short clip of the phone moving the Mac, and it converts better than any screenshot. It needs a real phone and Mac, so you have to film it yourself.

Film in one take with no music: the phone in your hand in the foreground, the Mac screen in focus behind it. Keep it to 30 seconds:

1. 0–5 s: tap a Mac in the Macs tab; it connects.
2. 5–12 s: move the pointer, scroll a web page with two fingers, pinch to zoom.
3. 12–20 s: three fingers up for Mission Control, then sideways to switch Spaces.
4. 20–26 s: Media tab, pause and play Spotify or YouTube, drag the volume.
5. 26–30 s: end card with "MacRemote · free and open source · github.com/Eeman1113/MacRemote".

Export a 1080p MP4 for X, Reddit and Product Hunt, and a GIF under 10 MB (about 720 px wide) for the top of the README. Put the GIF at `docs/assets/demo.gif` and it can be added to the README and the website.

## Weekly habits

- Ship a release every 2–3 weeks with a short changelog and a GIF, and post it in Discussions › Announcements.
- Answer every issue and discussion within a day. First-time contributors are more likely to come back when their first PR is reviewed fast.
- Keep 3–5 good first issues open.
- Re-check the list PRs weekly and fix whatever reviewers ask.
- Homebrew cask: allowed once the repo is 30 days old and has 225 stars. It also needs notarization (issue #4).
- F-Droid: the metadata is in the repo. Open a request at fdroiddata when you're ready. Skip IzzyOnDroid, which rejects apps built with AI code tools.
- Once a month, search Google and ask ChatGPT and Perplexity "free app to control my Mac from my phone", and check whether MacRemote shows up.
