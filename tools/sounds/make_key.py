# SX Fleet nøglelyd: genereret fra bunden (modalsyntese), ingen optagelser. Vi ejer rettighederne.
# Bilnøgle med metalring: korte metalliske stød (ring, nøgle, brik) og et stød mod en metalkrog.
import sys, numpy as np, scipy.signal as sg, scipy.io.wavfile as w
SR = 44100

def resonators(exc, modes, rng):
    out = np.zeros_like(exc)
    for f, decay, gain in modes:
        f = f * (0.97 + 0.06 * rng.random())
        r = np.exp(-1.0 / (decay * SR))
        th = 2 * np.pi * f / SR
        b, a = [1 - r], [1, -2 * r * np.cos(th), r * r]
        out += gain * sg.lfilter(b, a, exc)
    return out

def impact(n, at, strength, modes, rng, burst_ms=1.2, bright=6000):
    exc = np.zeros(n)
    i = int(at * SR)
    L = max(8, int(burst_ms / 1000 * SR))
    if i + L >= n: return exc
    noise = rng.standard_normal(L) * np.hanning(L) * strength
    bh, ah = sg.butter(2, bright / (SR / 2), "high")
    exc[i:i + L] = sg.lfilter(bh, ah, noise)
    return resonators(exc, modes, rng)

KEY = [(3150, .030, .35), (5900, .045, 1.0), (7600, .040, .9), (9800, .030, .7), (11700, .035, .8),
       (13600, .025, .5), (16000, .020, .45)]
RING = [(4300, .060, .6), (6400, .070, .8), (8900, .050, .6), (12300, .040, .5)]
HOOK = [(1850, .090, .5), (2700, .110, .9), (4150, .080, .7), (6900, .060, .5)]

def make(kind, seed):
    rng = np.random.default_rng(seed)
    n = int(0.55 * SR)
    y = np.zeros(n)
    t0 = 0.02
    if kind == "take":   # løft af krogen, så klirrer ring og nøgle
        y += impact(n, t0, 1.0, HOOK, rng, 2.0, 1500)
        start = t0 + 0.035
    else:                 # klirrer på vej hen, slutter med stødet mod krogen
        start = t0
    times = np.sort(start + np.cumsum(rng.uniform(0.006, 0.028, 11)))
    for k, t in enumerate(times):
        s = (0.55 + 0.45 * rng.random()) * (1.0 - 0.05 * k)
        y += impact(n, t, s, KEY if rng.random() < 0.6 else RING, rng, 0.6 + rng.random(), 5000)
    if kind == "hang":
        y += impact(n, times[-1] + 0.03, 1.1, HOOK, rng, 2.0, 1500)
        y += impact(n, times[-1] + 0.075, 0.45, KEY, rng, 0.8, 5000)  # nøglen falder på plads
    # lidt rumklang (kort, tæt)
    ir = rng.standard_normal(int(0.06 * SR)) * np.exp(-np.linspace(0, 9, int(0.06 * SR))) * 0.05
    y = y + sg.fftconvolve(y, ir)[:n]
    bh, ah = sg.butter(2, 900 / (SR / 2), "high")
    y = sg.lfilter(bh, ah, y)
    fade = np.ones(n); fl = int(0.08 * SR); fade[-fl:] = np.linspace(1, 0, fl)
    y *= fade
    return y / np.abs(y).max() * 0.8

if __name__ == "__main__":
    out = sys.argv[1]
    for kind, seed in (("take", 7), ("hang", 11)):
        w.write(f"{out}/key-{kind}.wav", SR, (make(kind, seed) * 32767).astype(np.int16))
