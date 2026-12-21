import sys; sys.path.insert(0, '../../work')
from synthlib import *
M = Mix(21.0)
# slow chords, one every 4 s: Dmaj7  Bm7  Gmaj7  A
CH = [[50, 57, 61, 66], [47, 54, 57, 62], [43, 50, 54, 59], [45, 52, 57, 61]]
for b in range(5):
    st = b * 4.0
    if st >= 18.4: break
    c = CH[b % 4]
    L = min(4.6, 18.6 - st)
    pad = lp(tone(c[0] + 12, L, 4, 2.0, (-.05, .05)) + tone(c[2] + 12, L, 4, 2.0, (-.05, .05)), 900)
    M.add(pad * env_adsr(len(pad), 1.2, .5, .8, 1.2, L - 1.2), st, .05)
    M.add(epiano(c[0], 3.5), st, .22)               # root
    for k, m in enumerate([c[1] + 12, c[2] + 12, c[3] + 12]):
        if st + 1 + k * 1.0 < 18.4:
            M.add(epiano(m, 2.5), st + 1.0 + k * 1.0, .12, pan=(-.3, .1, .3)[k])
# the menu-bar click, plain
M.add(click(), 6.2, .16)
# hard stop at 18.4: the punchline lands in silence
k0, k1 = int(18.25*SR), int(18.5*SR)
for ch in (M.L, M.R):
    ch[k0:k1] *= np.linspace(1, 0, k1-k0); ch[k1:] = 0
# silence before the punchline, then one note after it lands
M.add(epiano(62, 3.0), 19.6, .16)
M.add(epiano(69, 3.0), 19.6, .08, pan=.2)
M.write('music.wav', wet=.45, ir_len=1.4, ir_decay=4.5, fade_out_at=20.4, peak=.5)
print('ok')
