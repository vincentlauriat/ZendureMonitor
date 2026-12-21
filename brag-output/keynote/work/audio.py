import sys; sys.path.insert(0, '../../classic/work')
from synthlib import *
M = Mix(21.0)
# E  C#m  A  B   (bar = 2 s at 120 BPM)
CH = [[52, 56, 59, 64], [49, 56, 61, 64], [45, 52, 57, 61], [47, 54, 59, 63]]
ROOT = [40, 37, 45, 47]
DROP, BACK = 14.0, 16.5
def chord_i(t): return int(t // 2) % 4
# pad under everything except the drop
for b in range(7):
    st = b * 2.0
    if st >= DROP: break
    c = CH[b % 4]; L = min(2.0, DROP - st)
    s = lp(sum(tone(m + 12, L + .5, 4, 1.8, (-.02, .02)) for m in c) / 4, 1200)
    M.add(s * env_adsr(len(s), .2, .2, .85, .5, L), st, .26 if st < 3 else .16)
# pulsing e-piano chord stabs on 8ths, accent on the beat
for i in range(int(.5 / .25), int(DROP / .25)):
    st = i * .25; c = CH[chord_i(st)]
    g = (.07 if i % 2 else .10) * ((.55 + .45 * st / 3.0) if st < 3 else 1.0)
    for k, m in enumerate(c[1:]):
        M.add(epiano(m + 12, .5), st, g * .55, pan=(-.25, 0, .25)[k])
# bass + light kick + shaker from 3.0
for i in range(int(3.0 / .5), int(DROP / .5)):
    st = i * .5
    M.add(pluck(midi(ROOT[chord_i(st)]), .45, 500, 5, 5), st, .30)
    M.add(boom(.35, 48) * .9, st, .22)
for i in range(int(3.0 / .25), int(DROP / .25)):
    if i % 2:
        n = int(.05 * SR); tt = np.arange(n) / SR; h = rng.standard_normal(n); h = (h - lp(h, 6500)) * np.exp(-tt * 60)
        M.add(h, i * .25, .04, pan=.3)
# reveal swooshes, stat pops in key
for c in (3.0, 7.0, 10.5):
    M.add(swell(.5, 3000), c - .5, .06)
for k, (tt0, m) in enumerate([(7.2, 76), (7.75, 80), (8.3, 83)]):
    M.add(bell(m, 1.4), tt0, .10, pan=(-.4, 0, .4)[k])
# "One more thing…": the band stops; one suspended B under it
s = lp(tone(59, 2.8, 4, 1.8, (-.02, .02)) + tone(64, 2.8, 4, 1.8, (-.02, .02)), 900)
M.add(s * env_adsr(len(s), .8, .3, .8, .5, 2.4), 14.1, .10)
# the reveal: full E major, kick, sparkle
s = lp(sum(tone(m, 4.6, 5, 1.6, (-.02, .02)) for m in [40, 52, 56, 59, 64, 68, 71]) / 7, 2200)
M.add(s * env_adsr(len(s), .02, .5, .75, 2.0, 2.8), BACK, .55)
M.add(boom(1.6, 40), BACK, .55)
for i in range(int(BACK / .25) + 2, int(20.0 / .25)):
    st = i * .25; c = [56, 59, 64]
    M.add(epiano(c[i % 3] + 12, .5), st, .05, pan=(-.25, 0, .25)[i % 3])
M.add(bell(83, 2.5), BACK, .10); M.add(bell(88, 2.5), BACK + .1, .06, pan=.3)
M.add(bell(76, 2.5), 17.6, .07, pan=-.3)
M.write('music.wav', wet=.5, ir_len=1.8, ir_decay=3.5, fade_out_at=19.9, peak=.88)
print('ok')
