# MacRemote launch reel

A 16.6-second vertical video (1080×1920, 60 fps). It is cut to **130 BPM**: there is a hard cut or hit on every beat from 0:01.8 onward, and the end card lands on 0:14.8.

| File | Use it for |
| --- | --- |
| `MacRemote-reel-for-instagram-song.mp4` | **Instagram / TikTok.** Voiceover and sound effects only. Add the song in the app (see below). |
| `MacRemote-reel-with-song.mp4` | Your own use, X, YouTube. "Young Black & Rich" (Melly Mike) mixed in: the song starts at **0:45.78**, so its bass drop lands on the icon flash at 0:01.85. Uploads with a copyrighted song baked in can be muted or limited, so on Instagram add the song in the app instead. |
| `MacRemote-reel-with-music.mp4` | X, Product Hunt, YouTube Shorts, LinkedIn, README. An original phonk-style beat made for this video, with voiceover. Royalty free. |
| `MacRemote-reel-silent.mp4` | Your own edit or a different song. |
| `MacRemote-reel-cover.jpg` | Reel cover image (the end card). |

The voiceover lines are "Stay on the couch." and "MacRemote. It's free.", made with Caramel-2 (male voice, Apache-2.0, commercial use allowed).

## Which song

These come from scrolling app-launch, tech-edit and aura-farming reels on 2026-12-24 and reading each reel's audio.

| Song | Seen on | Why |
| --- | --- | --- |
| **Young Black & Rich, Melly Mike** (first pick) | #aurafarming: 103M and 22M plays on the two biggest reels | The aura-farming sound. It's **130 BPM, the same tempo as the edit**, so every cut hits the beat |
| matrix (bl studio loop) (slowed), chrmbchrmb | #aurafarming, 51M plays | Darker and slower. Cuts land on every other beat |
| AKAI (Slowed), UdieNnx, HXVSAGE, Mc Luizinho | the Apple match-cut tech edit (590k plays) | The tech-edit phonk sound |
| Money Trees, Kendrick Lamar | glide.xyz app launch (40k plays) | A laid-back "we're live" launch feel |

Most top #applaunch reels use "Original audio" (custom sound design). That's what `MacRemote-reel-with-music.mp4` is, if you'd rather not use a licensed song.

## Posting it on Instagram

1. AirDrop `MacRemote-reel-for-instagram-song.mp4` and the cover to your phone.
2. New Reel › pick the video › **Audio** › search **Young Black & Rich**.
3. Drag the song's start point to about **0:45.8**, just before the bass drops back in after the quiet breakdown. The drop should land on the app icon flash at 0:01.8. That's the timing in the official music video audio. If Instagram's version is offset, nudge it until the drop hits the flash.
4. **Audio** › **Volume**: song about 70, original audio (voice + hits) about 60.
5. Cover › **Add from camera roll** › `MacRemote-reel-cover.jpg`.

**Caption**

```
stay on the couch. 🛋️

MacRemote turns your phone into a MacBook trackpad, keyboard and media remote for your Mac. New in 0.5: see your Mac's screen live on your phone.

free. open source. no account. end-to-end encrypted.
iPhone + Android · Mac (Intel + Apple Silicon)

link in bio 🔗 github.com/Eeman1113/MacRemote

#macos #macbook #iphone #android #productivity #opensource #macapps #setup #techtok #aurafarming
```

Put the GitHub link in your bio before posting.

## Re-render

The source is in `tools/reel/`: `reel.html` (the animation), `render.js` (Chrome renders each frame), `music.py` (the beat), and `mux.sh` (the audio mix).
