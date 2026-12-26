"""80 · A guitar amplifier and a measured cabinet for clean (DI) guitar recordings.

The first distorted bank (73) was one tanh with +28 dB in front, at 48 kHz, and a cabinet made of three equaliser bands:
aliasing between the harmonics and a hollow, plastic tone. Here a clean recording goes through what a guitarist's chain
does: an expander against the hum, a tight low cut and a mid push (an overdrive pedal), two or three asymmetric valve stages
with coupling filters between them, a tone stack, a power stage, all 8× oversampled, and then the cabinet.

The cabinet (`irs/v30-sm57-r14.json`) is measured, not drawn: the EG-IPT data set (Fiorini, Brochec, Borg, Pasini, CC BY 4.0)
recorded the same notes as a direct signal and through an EVH 5150 III and a Mesa 4×12 with Celestion V30 speakers, miked
with an SM57 and a Peluso R14; `cabinet_from_pairs` divides one by the other. Above 4.5 kHz the guitar holds too little signal to
measure, so the curve goes on at 24 dB per octave.

numpy only; deterministic.
"""
from __future__ import annotations

import json
from pathlib import Path

import numpy as np

RATE = 48_000
OVER = 8
IR_FILE = Path(__file__).resolve().parent / "irs" / "v30-sm57-r14.json"
TAPS = 2048

# gain per stage in dB, the low cut and mid push in front, the tone stack (Hz, dB, octaves)
VOICES: dict[str, dict] = {
    # tight and dense: palm mutes, breakdowns, nu and alternative metal
    "highgain": {"cut": 110, "push": (800, 7.0, 1.6), "stages": (22.0, 11.0, 7.0), "bias": (0.18, 0.26, 0.08),
                 "tone": ((110, 2.0, 1.0), (500, -2.5, 1.4), (2600, 2.0, 1.2)), "power": 4.0, "gate": -58.0},
    # open and dynamic: classic and hard rock
    "crunch": {"cut": 75, "push": (900, 3.0, 2.0), "stages": (20.0, 8.0), "bias": (0.22, 0.14),
               "tone": ((140, 1.0, 1.0), (650, 2.0, 1.4), (2400, 1.5, 1.2)), "power": 3.0, "gate": -62.0},
}


def _apply(x: np.ndarray, rate: float, response) -> np.ndarray:
    n = 1 << int(np.ceil(np.log2(len(x) + rate * 0.25)))
    f = np.fft.rfftfreq(n, 1 / rate)
    return np.fft.irfft(np.fft.rfft(x, n) * response(f), n)[: len(x)]


def highpass(x, rate, hz, order=1):
    def h(f):
        s = 1j * f / hz
        return (s / (1 + s)) ** order
    return _apply(x, rate, h)


def lowpass(x, rate, hz, order=1):
    return _apply(x, rate, lambda f: 1 / (1 + 1j * f / hz) ** order)


def bell(x, rate, hz, db, octaves):
    gain = 10 ** (db / 20)
    q = 1 / (2 * np.sinh(np.log(2) / 2 * octaves))

    def h(f):
        s = 1j * f / hz
        a = np.sqrt(gain)
        return (s * s + s * a / q + 1) / (s * s + s / (a * q) + 1)
    return _apply(x, rate, h)


def resample(x: np.ndarray, factor: float) -> np.ndarray:
    """Band-limited resampling of a whole recording (its ends are silent or faded)."""
    pad = 4096
    y = np.concatenate([np.zeros(pad), x, np.zeros(pad)])
    y = np.concatenate([y, np.zeros((-len(y)) % 64)])
    m = int(round(len(y) * factor))
    spectrum = np.fft.rfft(y)
    out = np.zeros(m // 2 + 1, complex)
    k = min(len(out), len(spectrum))
    out[:k] = spectrum[:k]
    z = np.fft.irfft(out, m) * (m / len(y))
    a = int(round(pad * factor))
    return z[a: a + int(round(len(x) * factor))]


def envelope(x: np.ndarray, rate: float, ms: float) -> np.ndarray:
    n = max(1, int(rate * ms / 1000))
    power = np.convolve(x * x, np.ones(n) / n, "same")
    return np.sqrt(np.maximum(power, 0))


def expander(x: np.ndarray, rate: float, threshold: float, ratio: float = 3.0) -> np.ndarray:
    """Turns the recording's hum and hiss down before the gain makes them loud (dB re the recording's peak)."""
    level = 20 * np.log10(envelope(x, rate, 30) / (np.abs(x).max() + 1e-12) + 1e-9)
    down = np.clip((level - threshold) * (ratio - 1), -60, 0)
    n = int(rate * 0.02)
    down = np.convolve(np.pad(down, n, "edge"), np.ones(2 * n + 1) / (2 * n + 1), "valid")[: len(x)]
    return x * 10 ** (down / 20)


def valve(x: np.ndarray, bias: float) -> np.ndarray:
    """An asymmetric soft clip (even harmonics too), without its direct current."""
    return np.tanh(x + bias) - np.tanh(bias)


def cabinet() -> np.ndarray:
    return np.array(json.loads(IR_FILE.read_text())["taps"])


def minimum_phase(magnitude: np.ndarray) -> np.ndarray:
    """The minimum-phase impulse response of a magnitude on an rfft grid."""
    n = 2 * (len(magnitude) - 1)
    cepstrum = np.fft.irfft(np.log(np.maximum(magnitude, 1e-6)), n)
    fold = np.zeros(n)
    fold[0] = cepstrum[0]
    fold[1: n // 2] = 2 * cepstrum[1: n // 2]
    fold[n // 2] = cepstrum[n // 2]
    return np.fft.irfft(np.exp(np.fft.rfft(fold)), n)


def cabinet_from_pairs(pairs: list[tuple[np.ndarray, np.ndarray]]) -> np.ndarray:
    """|miked / direct| averaged over pairs of recordings of the same notes (cross-spectrum: noise that is in one only drops out)."""
    size = 16384
    window = np.hanning(size)
    cross = np.zeros(size // 2 + 1, complex)
    power = np.zeros(size // 2 + 1)
    for direct, miked in pairs:
        n = min(len(direct), len(miked))
        for a in range(0, n - size, size // 2):
            x, y = np.fft.rfft(direct[a: a + size] * window), np.fft.rfft(miked[a: a + size] * window)
            cross += y * x.conj()
            power += np.abs(x) ** 2
    return np.abs(cross) / (power + 1e-7 * power.max())


def smooth_cabinet(curves: list[np.ndarray]) -> np.ndarray:
    """Third-of-an-octave smoothing of the mean of the microphones' curves, the edges carried on, as `TAPS` of impulse response."""
    size = 16384
    f = np.fft.rfftfreq(size, 1 / RATE)
    norm = [c / np.sqrt((c[(f > 150) & (f < 3000)] ** 2).mean()) for c in curves]
    mean = np.sqrt(np.mean([c ** 2 for c in norm], axis=0))
    out = np.zeros_like(mean)
    for i, hz in enumerate(f):
        h = min(max(hz, 75.0), 4500.0)
        band = (f >= h * 2 ** (-1 / 8)) & (f <= h * 2 ** (1 / 8))
        out[i] = np.sqrt((mean[band] ** 2).mean())
        if hz > 4500:
            out[i] *= (4500 / hz) ** 4
        if hz < 75:
            out[i] *= (max(hz, 1) / 75) ** 2
    taps = minimum_phase(out)[:TAPS]
    fade = np.ones(TAPS)
    fade[-512:] = np.hanning(1024)[512:]
    return taps * fade


def play(x: np.ndarray, voice: str, ir: np.ndarray | None = None) -> np.ndarray:
    """A clean mono recording at 48 kHz (first note at its start) → the miked amplifier, peak about −1 dBFS."""
    v = VOICES[voice]
    ir = cabinet() if ir is None else ir
    x = x - x.mean()
    x = expander(x, RATE, v["gate"])
    x = x / (np.abs(x).max() + 1e-12)
    x = highpass(x, RATE, v["cut"], 2)
    x = bell(x, RATE, *v["push"])
    rate = RATE * OVER
    y = resample(x, OVER)
    for index, (gain, bias) in enumerate(zip(v["stages"], v["bias"])):
        y = valve(y * 10 ** (gain / 20), bias)
        y = highpass(y, rate, 60 if index else 90)
        y = lowpass(y, rate, 7500 if index else 9500)
    y = resample(y, 1 / OVER)[: len(x)]
    for hz, db, octaves in v["tone"]:
        y = bell(y, RATE, hz, db, octaves)
    y = resample(y / (np.abs(y).max() + 1e-12), OVER)
    y = np.tanh(y * 10 ** (v["power"] / 20))
    y = resample(y, 1 / OVER)[: len(x)]
    n = len(y) + len(ir)
    size = 1 << int(np.ceil(np.log2(n)))
    y = np.fft.irfft(np.fft.rfft(y, size) * np.fft.rfft(ir, size), size)[: len(x)]
    return y * (0.89 / (np.abs(y).max() + 1e-12))
