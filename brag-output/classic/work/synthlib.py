import numpy as np, wave

SR = 44100
rng = np.random.default_rng(7)

def midi(m): return 440.0 * 2 ** ((m - 69) / 12)

def lp(x, fc):
    a = np.exp(-2 * np.pi * np.broadcast_to(fc, x.shape) / SR)
    y = np.empty_like(x); acc = 0.0
    for i in range(len(x)):
        acc = (1 - a[i]) * x[i] + a[i] * acc; y[i] = acc
    return y

def env_adsr(n, a, d, s, r, sus_len):
    A, D, R = int(a*SR), int(d*SR), int(r*SR); S = max(0, int(sus_len*SR) - A - D)
    e = np.concatenate([np.linspace(0, 1, A, False), np.linspace(1, s, D, False), np.full(S, s), np.linspace(s, 0, R)])
    return e[:n] if len(e) >= n else np.pad(e, (0, n - len(e)))

class Mix:
    def __init__(self, dur):
        self.N = int(SR * dur); self.L = np.zeros(self.N); self.R = np.zeros(self.N)
    def add(self, sig, start, gain=1.0, pan=0.0):
        i = int(start * SR); j = min(self.N, i + len(sig))
        if i >= self.N or i < 0: return
        s = sig[:j-i] * gain
        self.L[i:j] += s * np.sqrt((1 - pan) / 2) * 1.414
        self.R[i:j] += s * np.sqrt((1 + pan) / 2) * 1.414
    def write(self, path, wet=.55, ir_len=1.6, ir_decay=4.2, fade_out_at=None, peak=.9):
        def ir(seed):
            r = np.random.default_rng(seed); n = int(ir_len * SR); tt = np.arange(n) / SR
            return r.standard_normal(n) * np.exp(-tt * ir_decay) * .02
        def conv(x, h):
            m = len(x) + len(h); nfft = 1 << (m - 1).bit_length()
            return np.fft.irfft(np.fft.rfft(x, nfft) * np.fft.rfft(h, nfft), nfft)[:len(x)]
        L = self.L + wet * conv(self.L, ir(1)); R = self.R + wet * conv(self.R, ir(2))
        fade = np.ones(self.N); fi = int(.03 * SR); fade[:fi] = np.linspace(0, 1, fi)
        if fade_out_at:
            k = int(fade_out_at * SR); fade[k:] = np.linspace(1, 0, self.N - k) ** 1.5
        out = np.stack([L, R], 1) * fade[:, None]
        out /= np.max(np.abs(out)) / peak
        out = np.tanh(out * 1.15) / np.tanh(1.15) * (peak - .01)
        pcm = (out * 32767).astype(np.int16)
        with wave.open(path, 'wb') as w:
            w.setnchannels(2); w.setsampwidth(2); w.setframerate(SR); w.writeframes(pcm.tobytes())

def tone(m, dur, harm=5, roll=1.6, det=(0,)):
    n = int(dur * SR); tt = np.arange(n) / SR; s = np.zeros(n)
    for d in det:
        f = midi(m + d); s += sum(np.sin(2*np.pi*f*k*tt) / k**roll for k in range(1, harm + 1))
    return s / len(det)

def epiano(m, dur=2.5, g=1.0):
    n = int(dur * SR); tt = np.arange(n) / SR; f = midi(m)
    s = np.sin(2*np.pi*f*tt + .6*np.sin(2*np.pi*f*tt) * np.exp(-tt*3)) * np.exp(-tt*1.6)
    s += .25 * np.sin(2*np.pi*f*2*tt) * np.exp(-tt*4)
    s[:80] *= np.linspace(0, 1, 80); return s * g

def bell(m, dur=1.6, g=1.0):
    n = int(dur * SR); tt = np.arange(n) / SR; f = midi(m)
    s = np.sin(2*np.pi*f*tt) * np.exp(-tt*3) + .4*np.sin(2*np.pi*f*2.0*tt) * np.exp(-tt*5) + .15*np.sin(2*np.pi*f*3.01*tt) * np.exp(-tt*8)
    s[:60] *= np.linspace(0, 1, 60); return s * g

def swell(dur, top=2800):
    n = int(dur * SR); tt = np.arange(n) / SR
    s = lp(rng.standard_normal(n), 300 + top * (tt/dur)**2)
    return s * (tt/dur)**2.2 * np.concatenate([np.ones(n - 600), np.linspace(1, 0, 600)])

def click(m=93):
    n = int(.05 * SR); tt = np.arange(n) / SR
    return np.sin(2*np.pi*midi(m)*tt) * np.exp(-tt*120) + .5*lp(rng.standard_normal(n), 4000) * np.exp(-tt*200)

def boom(dur=2.5, f0=38):
    n = int(dur * SR); tt = np.arange(n) / SR
    f = f0 + 60 * np.exp(-tt * 18)
    s = np.sin(2*np.pi*np.cumsum(f)/SR) * np.exp(-tt * 2.2)
    s += .35 * lp(rng.standard_normal(n), 900) * np.exp(-tt * 9)
    s[:60] *= np.linspace(0, 1, 60); return s

def pluck(f, dur, bright=2500, harm=6, decay=6.0):
    n = int(dur * SR); tt = np.arange(n) / SR
    s = sum(np.sin(2*np.pi*f*k*tt) / k**1.3 for k in range(1, harm))
    s = lp(s, bright) * np.exp(-tt * decay); s[:80] *= np.linspace(0, 1, 80); return s
