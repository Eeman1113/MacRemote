"""Original 130 BPM phonk-style bed + SFX for the MacRemote reel. Everything is synthesized here (royalty free).
python3 music.py out_dir   -> beat.wav (music + sfx), sfx.wav (sfx only, for layering under an Instagram song)
"""
import sys, numpy as np, wave

SR = 48000
BPM = 130
BEAT = 60 / BPM
BEATS = 36
N = int(SR * (BEATS * BEAT + 1.2))
rng = np.random.default_rng(7)
t_all = np.arange(N) / SR

def buf(): return np.zeros((N, 2))
def at(b): return int(b * BEAT * SR)

def add(dst, sig, start, gain=1.0, pan=0.0):
    if sig.ndim == 1:
        l = np.cos((pan + 1) * np.pi / 4); r = np.sin((pan + 1) * np.pi / 4)
        sig = np.stack([sig * l * 1.414, sig * r * 1.414], 1)
    s = max(0, start); e = min(N, start + len(sig))
    if e > s: dst[s:e] += sig[s - start:e - start] * gain

def env(n, a=0.002, d=0.2, curve=4.0):
    t = np.arange(n) / SR
    att = np.clip(t / max(a, 1e-4), 0, 1)
    return att * np.exp(-t / d * curve / 4)

def lp(x, cutoff):
    # one-pole low-pass, cutoff may be an array
    c = np.broadcast_to(np.asarray(cutoff, float), x.shape[:1])
    a = np.exp(-2 * np.pi * c / SR)
    y = np.empty_like(x); z = np.zeros(x.shape[1:]) if x.ndim > 1 else 0.0
    for i in range(len(x)):
        z = (1 - a[i]) * x[i] + a[i] * z; y[i] = z
    return y

def hp(x, cutoff):
    return x - lp(x, cutoff)

# ---------- instruments
def kick(len_s=0.55):
    n = int(SR * len_s); t = np.arange(n) / SR
    f = 42 + 140 * np.exp(-t * 32)
    ph = 2 * np.pi * np.cumsum(f) / SR
    s = np.sin(ph) * np.exp(-t * 5.5)
    click = rng.standard_normal(n) * np.exp(-t * 300) * 0.25
    return np.tanh((s + click) * 2.2) * 0.9

def b808(freq, len_s, glide_to=None):
    n = int(SR * len_s); t = np.arange(n) / SR
    f = np.full(n, freq) if glide_to is None else freq * (glide_to / freq) ** np.clip(t / (len_s * 0.35), 0, 1)
    ph = 2 * np.pi * np.cumsum(f) / SR
    s = np.sin(ph) + 0.25 * np.sin(2 * ph)
    e = np.clip(t / 0.004, 0, 1) * np.exp(-t * 3.2)
    return np.tanh(s * e * 1.6) * 0.6

def clap():
    n = int(SR * 0.35); t = np.arange(n) / SR
    noise = rng.standard_normal(n)
    e = sum(np.exp(-np.clip(t - d, 0, None) * 90) * (t >= d) for d in (0, 0.011, 0.022)) + np.exp(-t * 14) * 0.6
    s = hp(noise * e, 900)
    return np.tanh(s * 1.4) * 0.55

def hat(open_=False):
    n = int(SR * (0.22 if open_ else 0.05)); t = np.arange(n) / SR
    s = hp(rng.standard_normal(n), 7000) * np.exp(-t * (14 if open_ else 90))
    return s * 0.28

def cowbell(freq, len_s=0.28):
    n = int(SR * len_s); t = np.arange(n) / SR
    s = (np.sign(np.sin(2 * np.pi * freq * t)) + np.sign(np.sin(2 * np.pi * freq * 1.48 * t))) * 0.5
    s = lp(s, 4200) * (np.clip(t / 0.002, 0, 1) * np.exp(-t * 9))
    return np.tanh(s * 3.0) * 0.32

def pad(freqs, len_s):
    n = int(SR * len_s); t = np.arange(n) / SR
    s = np.zeros(n)
    for f in freqs:
        for det in (-0.12, 0, 0.12):
            ph = rng.random()
            s += ((2 * ((f * (1 + det / 100) * t + ph) % 1)) - 1)
    s /= len(freqs) * 3
    s = lp(s, 900)
    e = np.clip(t / 0.8, 0, 1) * np.clip((len_s - t) / 0.8, 0, 1)
    return s * e * 0.35

def riser(len_s):
    n = int(SR * len_s); t = np.arange(n) / SR
    noise = rng.standard_normal(n)
    cut = 300 + 9000 * (t / len_s) ** 2
    s = lp(noise, cut) * (t / len_s) ** 2.2
    return s * 0.5

def whoosh(len_s=0.55):
    n = int(SR * len_s); t = np.arange(n) / SR
    x = t / len_s
    cut = 400 + 6000 * np.sin(np.pi * x) ** 2
    s = lp(rng.standard_normal(n), cut) * np.sin(np.pi * x) ** 1.5
    return s * 0.55

def impact(len_s=2.2):
    n = int(SR * len_s); t = np.arange(n) / SR
    f = 30 + 70 * np.exp(-t * 9)
    sub = np.sin(2 * np.pi * np.cumsum(f) / SR) * np.exp(-t * 1.6)
    noise = lp(rng.standard_normal(n), 2500) * np.exp(-t * 6) * 0.5
    return np.tanh((sub + noise) * 2.0) * 0.9

def reverse_swell(len_s=1.0):
    s = impact(len_s)[::-1] * 0 + lp(rng.standard_normal(int(SR * len_s)), 5000)
    t = np.arange(len(s)) / SR
    return s * (t / len_s) ** 3 * 0.45

def reverb(x, secs=2.2, mix=0.25):
    n = int(SR * secs); t = np.arange(n) / SR
    ir = rng.standard_normal((n, 2)) * np.exp(-t * 3.2)[:, None]
    ir = lp(ir, 3500)
    ir /= np.sqrt((ir ** 2).sum(0))
    out = np.zeros_like(x)
    L = len(x) + n - 1; F = 1 << (L - 1).bit_length()
    for c in range(2):
        out[:, c] = np.fft.irfft(np.fft.rfft(x[:, c], F) * np.fft.rfft(ir[:, c], F), F)[:len(x)]
    return x * (1 - mix) + out * mix * 2.5

# ---------- arrangement
music = buf(); sfx = buf()
root = 46.25          # F#1
minor = [0, 3, 5, 7, 10, 12]
def note(base, semi): return base * 2 ** (semi / 12)

drum_on = lambda b: (4 <= b < 16) or (20 <= b < 31.5)
# pad: intro, break, outro
add(music, pad([note(185, 0), note(185, 3), note(185, 7)], 4 * BEAT + .6), at(0), 0.9)
add(music, pad([note(185, -2), note(185, 3), note(185, 7)], 4 * BEAT + .6), at(16), 0.8)
add(music, pad([note(185, 0), note(185, 3), note(185, 10)], 4.5 * BEAT + 1), at(32), 1.0)
add(music, pad([note(370, 0), note(370, 7)], 32 * BEAT), at(4), 0.18)

# kicks / claps / hats (eighth-note grid)
kick_pat = [0, 1.5, 2.75]                 # per 4-beat bar, in beats (phonk-ish bounce)
for bar in range(0, 36, 4):
    for k in kick_pat:
        b = bar + k
        if drum_on(b): add(music, kick(), at(b), 0.75)
    for c in (1, 3):
        b = bar + c
        if drum_on(b): add(music, clap(), at(b), 0.8, pan=0.05)
for i in range(36 * 4):
    b = i / 4
    if not drum_on(b): continue
    if i % 2 == 0 or (b % 4 >= 3.5):                     # eighths, with a 16th roll at the end of each bar
        add(music, hat(open_=(i % 8 == 6)), at(b), 0.9 if i % 2 == 0 else 0.6, pan=0.25)

# 808 line (2-bar loop), glides
bass_seq = [(0, 0, 1.5, None), (1.5, 0, 1.25, None), (2.75, 3, 1.25, 0), (4, -2, 1.5, None), (5.5, -2, 1.25, None), (6.75, 5, 1.25, 7)]
for start in range(4, 32, 8):
    for (o, semi, ln, g) in bass_seq:
        b = start + o
        if drum_on(b):
            add(music, b808(note(root, semi), ln * BEAT, None if g is None else note(root, g)), at(b), 0.55)

# phonk cowbell melody (16ths), only in the two drops
cow = [12, None, 12, 15, None, 12, 10, None, 12, None, 15, 17, None, 15, 12, 10,
       12, None, 12, 15, None, 19, 17, None, 15, None, 12, 10, None, 12, 7, None]
for start in (4, 8, 20, 24):
    for j, s in enumerate(cow):
        b = start + j / 4 * 1.0 / 2 * 2 * 0.5 * 2   # 16th notes over 2 bars? keep it 8 beats -> 32 steps of 1/4 beat
        b = start + j * 0.25
        if s is not None and drum_on(b):
            add(music, cowbell(note(185 * 2, s - 12)), at(b), 0.95, pan=-0.2 if j % 2 else 0.2)
    # second half of each 8-beat phrase repeats the melody
    for j, s in enumerate(cow):
        b = start + 8 + j * 0.25
        if start in (4, 20) and s is not None and drum_on(b) and b < start + 12:
            add(music, cowbell(note(185 * 2, s - 12)), at(b), 0.7, pan=-0.2 if j % 2 else 0.2)

# ---------- SFX (also go into the music mix)
add(sfx, riser(2 * BEAT), at(2), 0.9)
add(sfx, reverse_swell(0.9), at(4) - int(0.9 * SR), 0.9)
add(sfx, impact(), at(4), 1.0)
for b in (7.35, 11.7, 19.7, 23.65, 27.7):
    add(sfx, whoosh(0.6), at(b), 0.8, pan=0.0)
for b in (12, 13, 14, 15, 24, 25, 26, 27):
    add(sfx, impact(0.6), at(b), 0.22)
add(sfx, riser(2 * BEAT), at(14), 0.5)
add(sfx, impact(1.6), at(16), 0.7)
add(sfx, riser(2 * BEAT), at(18), 0.8)
add(sfx, impact(1.4), at(20), 0.75)
add(sfx, reverse_swell(1.2), at(32) - int(1.2 * SR), 1.0)
add(sfx, impact(2.6), at(32), 1.1)

# break filter: duck the highs in beats 16..20 already done by arrangement; master
mix = reverb(music, 1.8, 0.18) + reverb(sfx, 2.4, 0.3)
sfx_only = reverb(sfx, 2.4, 0.3)

def master(x, target=0.89):
    x = x / (np.abs(x).max() + 1e-9) * 1.6
    x = np.where(np.abs(x) < 0.6, x, np.sign(x) * (0.6 + 0.4 * np.tanh((np.abs(x) - 0.6) / 0.4)))
    fade = np.ones(N); fl = int(SR * 0.9); fade[-fl:] = np.linspace(1, 0, fl) ** 2
    x *= fade[:, None]
    return x / (np.abs(x).max() + 1e-9) * target

def write(path, x):
    x = (np.clip(x, -1, 1) * 32767).astype('<i2')
    with wave.open(path, 'wb') as w:
        w.setnchannels(2); w.setsampwidth(2); w.setframerate(SR); w.writeframes(x.tobytes())

out = sys.argv[1] if len(sys.argv) > 1 else '.'
write(f'{out}/beat.wav', master(mix))
write(f'{out}/sfx.wav', master(sfx_only, 0.8))
print('ok', N / SR)
