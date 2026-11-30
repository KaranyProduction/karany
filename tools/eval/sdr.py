"""Scores separated backing tracks against official instrumentals.

    .venv/bin/python sdr.py fetch      # download beats listed in BEATS
    .venv/bin/python sdr.py score      # SI-SDR of each separator's music

Karaoke uploads are sometimes re-made or pitch-shifted, so each beat is
first time-aligned to the song by cross-correlation and kept only if it
really is the song's backing track (correlation with the mix >= 0.4).
Works on 16 kHz mono, the files transcribe.py caches.
"""
import json, pathlib, subprocess, sys, wave

import numpy as np

ROOT = pathlib.Path(__file__).parent
DATA = ROOT / "data"
BEATS = {
    "ngay-mai-em-di": "zNkXlRWZPF4", "cat-doi-noi-sau": "9y88YkxODRs",
    "hai-trieu-nam": "EqamqamwiVA", "bigcityboi": "6CxzEvPQXkk",
    "mang-tien-ve": "X04HB4u6dys", "ghen": "D_MtzKNnTaE",
    "nguoi-la-oi": "fKscsKoVFUM", "co-hen-voi-thanh-xuan": "hLcqWSoVewg",
    "see-tinh-cukak-remix": "z6HE1dr4S84",
}
# Inst and karaoke UVR models predict the backing track, and sherpa-onnx
# returns it as the first ("vocals") stem.
SWAPPED = {"UVR_MDXNET_KARA_2", "UVR-MDX-NET-Inst_HQ_4"}
SEPARATORS = ["spleeter", "UVR_MDXNET_9482", "UVR_MDXNET_KARA_2",
              "UVR-MDX-NET-Inst_HQ_4", "UVR-MDX-NET-Voc_FT"]


def read(path):
    with wave.open(str(path)) as w:
        return np.frombuffer(w.readframes(w.getnframes()), np.int16).astype(np.float64)


def fetch():
    for slug, video in BEATS.items():
        out = DATA / slug / "beat-16k.wav"
        if out.exists():
            continue
        src = DATA / slug / "beat-src"
        subprocess.run(["yt-dlp", "-q", "--no-warnings", "-f", "bestaudio", "-o",
                        f"{src}.%(ext)s", f"https://www.youtube.com/watch?v={video}"], check=True)
        source = next(DATA.glob(f"{slug}/beat-src.*"))
        subprocess.run(["ffmpeg", "-loglevel", "error", "-y", "-i", str(source),
                        "-ac", "1", "-ar", "16000", str(out)], check=True)
        source.unlink()


def align(mix, beat):
    """Shift of beat against mix (samples), and their correlation there."""
    n = 1 << int(np.ceil(np.log2(len(mix) + len(beat))))
    corr = np.fft.irfft(np.fft.rfft(mix, n) * np.conj(np.fft.rfft(beat, n)), n)
    window = 16000 * 10
    lags = np.concatenate([np.arange(0, window), np.arange(n - window, n)])
    best = lags[np.argmax(corr[lags])]
    shift = best if best < n // 2 else best - n
    a, b = overlap(mix, beat, shift)
    return shift, float(np.dot(a, b) / np.sqrt(np.dot(a, a) * np.dot(b, b)))


def overlap(x, ref, shift):
    """x[t] against ref[t - shift] where both exist."""
    if shift >= 0:
        x = x[shift:]
    else:
        ref = ref[-shift:]
    n = min(len(x), len(ref))
    return x[:n], ref[:n]


def si_sdr(estimate, reference):
    alpha = np.dot(estimate, reference) / np.dot(reference, reference)
    target = alpha * reference
    return 10 * np.log10(np.dot(target, target) / np.dot(target - estimate, target - estimate))


def score():
    rows = {}
    for slug in BEATS:
        folder = DATA / slug
        if not (folder / "beat-16k.wav").exists() or not (folder / "mix-16k.wav").exists():
            continue
        mix, beat = read(folder / "mix-16k.wav"), read(folder / "beat-16k.wav")
        shift, corr = align(mix, beat)
        if corr < 0.4:
            print(f"{slug:24} bỏ: beat không trùng nhạc nền (tương quan {corr:.2f})")
            continue
        row = {"mix": si_sdr(*overlap(mix, beat, shift))}
        for sep in SEPARATORS:
            tag = "" if sep == "spleeter" else f"-{sep}"
            stem = "vocals" if sep in SWAPPED else "music"
            path = folder / f"{stem}{tag}-16k.wav"
            if path.exists():
                row[sep] = si_sdr(*overlap(read(path), beat, shift))
        rows[slug] = row
        print(f"{slug:24} lệch {shift / 16:7.0f} ms, tương quan {corr:.2f}: "
              + "  ".join(f"{k}={v:5.1f}" for k, v in row.items()))
    json.dump(rows, open(ROOT / "results" / "sdr.json", "w"), indent=1)


if __name__ == "__main__":
    {"fetch": fetch, "score": score}[sys.argv[1]]()
