import sys; sys.path.insert(0, '../../work')
from synthlib import *
M = Mix(21.0)
CUTS = [3.4, 6.8, 10.6, 14.2, 17.4]
# chords per scene: Am  F  C  G  Am->E  | A (major) on the title
SC = [(0, 3.4, [45, 52, 57, 60, 64]), (3.4, 6.8, [41, 48, 53, 57, 60]), (6.8, 10.6, [48, 55, 60, 64, 67]),
      (10.6, 14.2, [43, 50, 55, 59, 62]), (14.2, 15.8, [45, 52, 57, 60, 64]), (15.8, 17.4, [40, 47, 52, 56, 59]),
      (17.4, 21.0, [45, 52, 57, 61, 64, 69])]
for a, b, notes in SC:
    L = b - a
    s = sum(tone(m, L + .8, 6, 1.4, (-.025, 0, .025)) for m in notes)
    s = lp(s / len(notes), 1100 if a < 17.4 else 1800)
    e = env_adsr(len(s), .35 if a else 2.0, .3, .9, .8, L)
    M.add(s * e, a, .20 if a < 17.4 else .45)
# low drone underneath, swelling over the opening
n = int(17.6 * SR); tt = np.arange(n) / SR
dr = lp(tone(33, 17.6, 8, 1.2, (-.03, .03)) + .6 * tone(40, 17.6, 6, 1.3, (-.03, .03)), 260)
M.add(dr * np.minimum(1, tt / 3.0) * np.concatenate([np.ones(n - int(.6*SR)), np.linspace(1, 0, int(.6*SR))]), 0, .5)
# ostinato from 6.8: staccato low strings, eighths at 120 BPM, building
for i in range(int(6.8 / .25), int(17.4 / .25)):
    st = i * .25
    root = [nn for a, b, nn in SC if a <= st < b][0][0]
    m = root + (12 if i % 2 else 0)
    g = .07 + .09 * (st - 6.8) / 10.6
    M.add(pluck(midi(m), .22, 1400, 7, 14), st, g, pan=(-.25 if i % 2 else .25))
# whooshes into each cut, impacts on them
for c in CUTS:
    M.add(swell(.55, 3500), c - .55, .10)
    M.add(boom(2.6 if c < 17.4 else 4.0, 36 if c < 17.4 else 30), c, .9 if c < 17.4 else 1.3)
# riser into the title
r = swell(1.6, 5000) * .7 + .25 * lp(tone(69, 1.6, 3, 1.5) * (np.arange(int(1.6*SR)) / (1.6*SR))**2, 3000)
M.add(r, 15.8, .16)
# capsule slam shimmer, word hits on SunRoad, title shimmer
M.add(bell(81, 2.0), 3.45, .10); M.add(bell(88, 2.0), 3.45, .05, pan=.3)
for k, tt0 in enumerate([7.0, 7.55, 8.1]):
    M.add(boom(.7, 55), tt0, .22)
M.add(bell(81, 3.0), 18.2, .09, pan=-.3); M.add(bell(85, 3.0), 18.35, .07, pan=.3); M.add(bell(88, 3.0), 18.5, .06)
M.write('music.wav', wet=.7, ir_len=2.4, ir_decay=2.6, fade_out_at=19.8, peak=.9)
print('ok')
