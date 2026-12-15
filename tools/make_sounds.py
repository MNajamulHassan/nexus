# Synthesizes MANHUNT's sound effects from scratch (no samples): playful, short, soft-edged.
import sys, wave, numpy as np
SR = 44100
out = sys.argv[1]

def env(n, attack=0.005, release=0.08):
    e = np.ones(n); a = int(attack*SR); r = min(int(release*SR), n)
    if a: e[:a] = np.linspace(0, 1, a)
    e[n-r:] *= np.linspace(1, 0, r) ** 2
    return e

def tone(freq, dur, shape='tri', decay=4.0, glide=None):
    n = int(dur*SR); t = np.arange(n)/SR
    f = np.full(n, freq) if glide is None else np.geomspace(freq, glide, n)
    ph = 2*np.pi*np.cumsum(f)/SR
    if shape == 'sine': w = np.sin(ph)
    elif shape == 'tri': w = 2/np.pi*np.arcsin(np.sin(ph))
    else:  # soft square: a few odd harmonics, rounder than a real square
        w = np.sin(ph) + np.sin(3*ph)/3*0.6 + np.sin(5*ph)/5*0.3
    w = w * np.exp(-decay*t) * env(n)
    return w

def seq(notes, gap=0.0):
    parts = []
    for spec in notes:
        parts.append(tone(*spec[:2], **(spec[2] if len(spec) > 2 else {})))
        if gap: parts.append(np.zeros(int(gap*SR)))
    return np.concatenate(parts)

def mix(*layers):
    n = max(int(s*SR)+len(l) for s, l in layers); o = np.zeros(n)
    for start, l in layers:
        s = int(start*SR); o[s:s+len(l)] += l[:n-s]
    return o

def save(name, x, peak=0.7, rate=SR):
    x = x / np.max(np.abs(x)) * peak
    if rate != SR: x = x[::SR//rate]  # only used on smooth, low-pitched music
    with wave.open(f'{out}/{name}.wav', 'wb') as w:
        w.setnchannels(1); w.setsampwidth(2); w.setframerate(rate)
        w.writeframes((x*32767).astype('<i2').tobytes())

N = lambda m: 440*2**((m-69)/12)  # MIDI note -> Hz
C5, E5, G5, A5, B5, C6, E6, G4, C4, E4, G3 = (N(m) for m in (72,76,79,81,83,84,88,67,60,64,55))

save('tap', tone(900, 0.05, 'sine', decay=40), peak=0.45)
save('match_start', seq([(C5,.09,{'shape':'sq','decay':6}),(E5,.09,{'shape':'sq','decay':6}),(G5,.22,{'shape':'sq','decay':6})]))
save('hunt_start', mix((0, tone(G4,.14,'sq',decay=8)), (.18, tone(C6,.42,'sq',decay=4)), (.18, tone(C6*1.005,.42,'tri',decay=4)*0.5)))
ping = tone(1250, .5, 'sine', decay=7, glide=1100)
save('reveal', mix((0, ping), (.16, ping*0.35), (.32, ping*0.12)), peak=0.6)
save('catch', mix((0, tone(380,.12,'tri',decay=3,glide=1100)), (.12, tone(E6,.28,'sq',decay=9))))
save('caught', seq([(G4,.16,{'shape':'tri','decay':3}),(E4,.16,{'shape':'tri','decay':3}),(C4,.38,{'shape':'tri','decay':3,'glide':C4*0.94})]))
save('task_start', seq([(E5,.07,{'shape':'sine','decay':20}),(A5,.1,{'shape':'sine','decay':15})]), peak=0.5)
sparkle = lambda at, notes, gain=.35: [(at+i*.045, tone(f,.18,'sine',decay=14)*gain) for i, f in enumerate(notes)]
save('task_done', mix((0, tone(B5,.08,'sq',decay=10)), (.08, tone(E6,.35,'sq',decay=6)),
                      *sparkle(.14, [N(91), N(95), N(100)])))
save('teammate_task', mix((0, tone(E6,.3,'sine',decay=9)), (0, tone(E6*2,.2,'sine',decay=14)*0.25)), peak=0.4)
save('red_alert', seq([(880,.12,{'shape':'tri','decay':2}),(660,.12,{'shape':'tri','decay':2}),(880,.12,{'shape':'tri','decay':2}),(660,.16,{'shape':'tri','decay':4})]), peak=0.6)
step = lambda f, d=.11: tone(f, d, 'sq', decay=5)
save('win', mix((0, step(C5)), (.11, step(E5)), (.22, step(G5)), (.33, step(E5)), (.44, step(G5)),
                (.55, tone(C6,.9,'sq',decay=2.2)), (.55, tone(E5,.9,'tri',decay=2.2)*.5), (.55, tone(G5,.9,'tri',decay=2.2)*.5),
                (.55, tone(N(48),.9,'tri',decay=2.5)*.6), *sparkle(.62, [N(96), N(100), N(103), N(108)], .25)))
save('lose', seq([(G4,.2,{'shape':'tri','decay':2}),(E4,.2,{'shape':'tri','decay':2}),(C4,.2,{'shape':'tri','decay':2}),(G3,.45,{'shape':'tri','decay':2.5,'glide':G3*0.95})]), peak=0.6)

save('select', mix((0, tone(G5,.06,'sine',decay=25)), (.05, tone(C6,.16,'tri',decay=12))), peak=0.5)
# card flip: a short filtered noise swish with a soft paper tick at the end
rng = np.random.default_rng(7); n = int(.12*SR); t = np.arange(n)/SR
noise = np.convolve(rng.standard_normal(n), np.ones(12)/12, 'same') * np.sin(np.pi*t/.12)**2
save('card_flip', mix((0, noise), (.1, tone(2400,.025,'sine',decay=90)*.6)), peak=0.35)
save('catch_miss', seq([(E4,.1,{'shape':'tri','decay':6}),(E4*0.94,.22,{'shape':'tri','decay':6,'glide':E4*0.8})]), peak=0.5)

# setup music: 8 bars at 96 bpm, C-Am-F-G twice, soft pad + plucked arpeggio + bass.
# Note tails past the end wrap to the start so the file loops without a seam.
beat = 60/96; L = int(32*beat*SR); music = np.zeros(L)
def put(at, x):
    s0 = int(at*SR) % L; end = s0+len(x)
    music[s0:min(end, L)] += x[:L-s0]
    if end > L: music[:end-L] += x[L-s0:]
chords = [(60,64,67), (57,60,64), (53,57,60), (55,59,62)] * 2
for bar, ch in enumerate(chords):
    t0 = bar*4*beat
    for m in ch:
        pad = tone(N(m), 4*beat+.4, 'sine', decay=.3); a = int(.6*SR); pad[:a] *= np.linspace(0, 1, a)
        put(t0, pad*.18)
    put(t0, tone(N(ch[0]-24), 1.8*beat, 'sine', decay=1.2)*.5)
    put(t0+2*beat, tone(N(ch[0]-24), 1.8*beat, 'sine', decay=1.2)*.35)
    arp = [ch[0]+12, ch[1]+12, ch[2]+12, ch[1]+12] * 2
    for i, m in enumerate(arp):
        put(t0+i*beat/2, tone(N(m), .5, 'tri', decay=6)*(.22 if i % 2 == 0 else .14))
save('setup_music', music, peak=0.6, rate=22050)
