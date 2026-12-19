import numpy as np, wave

SR = 44100
DUR = 21.0
N = int(SR * DUR)
rng = np.random.default_rng(7)
t_all = np.arange(N) / SR

def midi(m): return 440.0 * 2 ** ((m - 69) / 12)

def lp(x, fc):
    """one-pole low-pass, fc may be scalar or array"""
    a = np.exp(-2 * np.pi * np.broadcast_to(fc, x.shape) / SR)
    y = np.empty_like(x); acc = 0.0
    for i in range(len(x)):
        acc = (1 - a[i]) * x[i] + a[i] * acc; y[i] = acc
    return y

def env_adsr(n, a, d, s, r, sus_len):
    A, D, R = int(a*SR), int(d*SR), int(r*SR); S = max(0, int(sus_len*SR) - A - D)
    e = np.concatenate([np.linspace(0, 1, A, False), np.linspace(1, s, D, False), np.full(S, s), np.linspace(s, 0, R)])
    return e[:n] if len(e) >= n else np.pad(e, (0, n - len(e)))

L = np.zeros(N); R = np.zeros(N)
def add(sig, start, gain=1.0, pan=0.0):
    i = int(start * SR); j = min(N, i + len(sig))
    if i >= N: return
    s = sig[:j-i] * gain
    L[i:j] += s * np.sqrt((1 - pan) / 2) * 1.414
    R[i:j] += s * np.sqrt((1 + pan) / 2) * 1.414

# ---- harmony: A  F#m  D  E  (bar = 2 s at 120 BPM) ----
CH = {'A': [57, 61, 64, 69], 'F#m': [54, 57, 61, 66], 'D': [50, 54, 57, 62], 'E': [52, 56, 59, 64]}
PROG = ['A', 'F#m', 'D', 'E']
ROOT = {'A': 45, 'F#m': 42, 'D': 38, 'E': 40}
def chord_at(bar):
    return 'A' if bar * 2 >= 17.5 else PROG[bar % 4]

# ---- pad (soft detuned saw-ish, filtered) ----
for bar in range(11):
    c = chord_at(bar); st = bar * 2.0
    length = 2.0 if st < 17.5 else 0
    if bar * 2 + 2 > 17.5 and st < 17.5: length = 17.5 - st
    if length <= 0: continue
    n = int((length + .6) * SR); tt = np.arange(n) / SR
    sig = np.zeros(n)
    for m in CH[c]:
        for det in (-0.07, 0.07):
            f = midi(m + det)
            sig += sum(np.sin(2*np.pi*f*k*tt) / k**1.6 for k in range(1, 6))
    sig = lp(sig / 14, 1400 if st >= 3 else 1000 + 130 * st)
    sig *= env_adsr(n, .25, .2, .85, .6, length)
    add(sig, st, .34)

# final sustained A chord from 17.5
n = int(3.6 * SR); tt = np.arange(n) / SR; sig = np.zeros(n)
for m in [45, 57, 61, 64, 69, 73]:
    for det in (-0.06, 0.06):
        sig += sum(np.sin(2*np.pi*midi(m+det)*k*tt) / k**1.8 for k in range(1, 5))
sig = lp(sig / 16, 1600) * env_adsr(n, .05, .4, .7, 2.2, 1.4)
add(sig, 17.5, .36)

# ---- bass (root, 8ths from 3.0) ----
def pluck(f, dur, bright=2500, harm=6, decay=6.0):
    n = int(dur * SR); tt = np.arange(n) / SR
    s = sum(np.sin(2*np.pi*f*k*tt) / k**1.3 for k in range(1, harm))
    s = lp(s, bright) * np.exp(-tt * decay)
    s[:80] *= np.linspace(0, 1, 80)
    return s
for i in range(int(3.0/0.25), int(17.5/0.25)):
    st = i * 0.25
    if i % 2: continue
    c = chord_at(int(st // 2))
    add(pluck(midi(ROOT[c]), .45, 600, 5, 5), st, .28)

# ---- arp (16ths from 3.0, chord tones up an octave) ----
pat = [0, 2, 1, 3, 2, 1, 3, 2]
for i in range(int(1.0/0.125), int(17.5/0.125)):
    st = i * 0.125
    c = CH[chord_at(int(st // 2))]
    m = c[pat[i % 8]] + 12
    g = (.05 + .035 * min(1, (st - 1) / 2)) if st < 7 else .11
    add(pluck(midi(m), .35, 3200, 5, 11), st, g, pan=0.35 * np.sin(i * 0.7))

# ---- drums ----
def kick():
    n = int(.35 * SR); tt = np.arange(n) / SR
    f = 50 + 70 * np.exp(-tt * 30)
    s = np.sin(2*np.pi*np.cumsum(f)/SR) * np.exp(-tt * 9)
    s[:40] *= np.linspace(0, 1, 40); return s
def hat():
    n = int(.06 * SR); tt = np.arange(n) / SR
    s = rng.standard_normal(n); s = s - lp(s, 7000)
    return s * np.exp(-tt * 70)
K, H = kick(), hat()
for i in range(int(3.0/0.5), int(17.5/0.5)):
    add(K, i * .5, .36)
for i in range(int(7.0/0.25), int(17.5/0.25)):
    if i % 2: add(H, i * .25, .05, pan=.25)

# ---- SFX, tuned to A major, sitting under the music ----
def bell(m, dur=1.6, g=1.0):
    n = int(dur * SR); tt = np.arange(n) / SR; f = midi(m)
    s = np.sin(2*np.pi*f*tt) * np.exp(-tt*3) + .4*np.sin(2*np.pi*f*2.0*tt) * np.exp(-tt*5) + .15*np.sin(2*np.pi*f*3.01*tt) * np.exp(-tt*8)
    s[:60] *= np.linspace(0, 1, 60); return s * g
def swell(dur):
    n = int(dur * SR); tt = np.arange(n) / SR
    s = rng.standard_normal(n); s = lp(s, 300 + 2500 * (tt/dur)**2)
    return s * (tt/dur)**2.2 * np.concatenate([np.ones(n - 600), np.linspace(1, 0, 600)])
def click():
    n = int(.05 * SR); tt = np.arange(n) / SR
    s = np.sin(2*np.pi*midi(93)*tt) * np.exp(-tt*120) + .5*lp(rng.standard_normal(n), 4000) * np.exp(-tt*200)
    return s

# count-up: soft rising shimmer, landing bell on 612 W
add(swell(1.6), .3, .05)
add(bell(81, 2.0), 1.9, .16); add(bell(76, 2.0), 1.9, .08, pan=.3)
# poll pulse
add(bell(88, 1.0), 2.05, .05, pan=-.3)
# capsule flies to the menu bar
add(swell(.7), 2.8, .07)
# cursor click + panel drop
add(click(), 4.0, .22)
add(bell(73, 1.2), 4.08, .07, pan=.4)
# typing ticks (background)
for k in range(10):
    add(click() * .5, 7.5 + k * .06, .05, pan=.2)
for k in range(10):
    add(click() * .5, 8.85 + k * .06, .05, pan=-.1)
# values light up (612, 75, 380, then the Smart CT 412)
for k, m in enumerate([81, 85, 88, 93]):
    add(bell(m, .9), 9.75 + k * .12, .05, pan=-.3 + .2 * k)
# Smart CT tile highlight
add(bell(85, 1.4), 11.5, .06, pan=-.2)
# swells into each cut
for c in (7.0, 10.5, 14.0, 17.5):
    add(swell(.6), c - .6, .06)
# outro icon chime
add(bell(69, 3.0), 17.62, .14); add(bell(76, 3.0), 17.62, .08, pan=.3); add(bell(81, 3.0), 17.75, .07, pan=-.3)

# ---- room reverb (shared space) ----
def ir(seed):
    r = np.random.default_rng(seed); n = int(1.6 * SR); tt = np.arange(n) / SR
    return r.standard_normal(n) * np.exp(-tt * 4.2) * .02
def conv(x, h):
    m = len(x) + len(h); nfft = 1 << (m - 1).bit_length()
    return np.fft.irfft(np.fft.rfft(x, nfft) * np.fft.rfft(h, nfft), nfft)[:len(x)]
wetL, wetR = conv(L, ir(1)), conv(R, ir(2))
L2, R2 = L + .55 * wetL, R + .55 * wetR

# ---- master: gentle bus, fades, soft limiter ----
fade = np.ones(N)
fi = int(.03 * SR); fade[:fi] = np.linspace(0, 1, fi)
fo0 = int(19.6 * SR); fade[fo0:] = np.linspace(1, 0, N - fo0) ** 1.5
out = np.stack([L2, R2], 1) * fade[:, None]
out /= np.max(np.abs(out)) / 0.9
out = np.tanh(out * 1.15) / np.tanh(1.15) * 0.89
pcm = (out * 32767).astype(np.int16)
with wave.open('music.wav', 'wb') as w:
    w.setnchannels(2); w.setsampwidth(2); w.setframerate(SR); w.writeframes(pcm.tobytes())
print('ok', pcm.shape)
