"""Checks word timing without word-level references: sung syllables mostly
start where the separated vocal gets louder (an onset). For each way of
timing syllables (dump_words.dart), measures how far each syllable start is
from the nearest vocal onset. Closer than evenly spread syllables means the
word times carry real information.

    dart run tools/eval/dump_words.dart results/<dir> results/words.json
    .venv/bin/python word_onsets.py results/words.json
"""
import json, pathlib, sys, wave

import numpy as np

ROOT = pathlib.Path(__file__).parent


def onsets(path, per_second=3.0):
    """The strongest vocal onsets, about [per_second] of them on average,
    at least 120 ms apart: about the pace of sung syllables."""
    with wave.open(str(path)) as w:
        x = np.frombuffer(w.readframes(w.getnframes()), np.int16).astype(np.float32)
    hop, n = 160, 1024  # 10 ms hops at 16 kHz
    frames = np.lib.stride_tricks.sliding_window_view(x, n)[::hop] * np.hanning(n)
    spec = np.log1p(np.abs(np.fft.rfft(frames, axis=1))[:, 4:200])  # ~60-3100 Hz
    flux = np.maximum(spec[1:] - spec[:-1], 0).sum(axis=1)
    flux = (flux - flux.mean()) / (flux.std() + 1e-9)
    local = [i for i in range(12, len(flux) - 12) if flux[i] == flux[i - 12:i + 13].max()]
    keep = int(len(flux) / 100 * per_second)
    strongest = sorted(local, key=lambda i: -flux[i])[:keep]
    return np.array(sorted(strongest)) * 10 + 10  # ms


def main():
    data = json.load(open(sys.argv[1]))
    totals = {}
    for slug, ways in data.items():
        found = onsets(ROOT / "data" / slug / "vocals-16k.wav")
        for name, times in ways.items():
            t = np.array(times)[:, None]
            totals.setdefault(name, []).extend(np.abs(t - found[None, :]).min(axis=1))
    print("cách tính mốc chữ        trung vị   ≤100ms   ≤200ms")
    for name, d in totals.items():
        d = np.array(d)
        print(f"{name:22} {np.median(d):7.0f}ms  {np.mean(d <= 100):6.1%}  {np.mean(d <= 200):6.1%}")


if __name__ == "__main__":
    main()
