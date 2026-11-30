"""Runs the app's lyrics pipeline on the evaluation songs, on the Mac.

Mirrors lib/separator.dart (Spleeter in 10 s blocks with 1 s context) and
_lyrics() in lib/karaoke_engine.dart (RMS pause detection, Whisper per
phrase). Writes results/<config>/<slug>.json in the app's lyrics.json format:
[{"start": ms, "end": ms, "text": "..."}].

    .venv/bin/python transcribe.py                 # app defaults
    .venv/bin/python transcribe.py --input mix     # skip separation
"""
import argparse, json, math, pathlib, subprocess, time, wave

import numpy as np
import sherpa_onnx

ROOT = pathlib.Path(__file__).parent
MODELS = ROOT / "models"
RATE = 44100


def read_wav(path):
    with wave.open(str(path)) as w:
        data = np.frombuffer(w.readframes(w.getnframes()), np.int16)
        return data.reshape(-1, w.getnchannels())


def write_wav(path, samples, rate, channels):
    with wave.open(str(path), "wb") as w:
        w.setnchannels(channels)
        w.setsampwidth(2)
        w.setframerate(rate)
        w.writeframes(samples.astype(np.int16).tobytes())


SEPARATION_TIMES = {}


def separate(mix, separator="spleeter", block_seconds=20):
    """Same blocks (20 s), margins and padding as separator.dart. Returns the
    vocals and the music (accompaniment), int16 stereo. [separator] is
    "spleeter" or the file name of a UVR MDX-Net model in models/."""
    if separator == "spleeter":
        model_config = sherpa_onnx.OfflineSourceSeparationModelConfig(
            spleeter=sherpa_onnx.OfflineSourceSeparationSpleeterModelConfig(
                vocals=str(MODELS / "vocals.fp16.onnx"),
                accompaniment=str(MODELS / "accompaniment.fp16.onnx"),
            ),
            num_threads=2,  # as the app
        )
    else:
        model_config = sherpa_onnx.OfflineSourceSeparationModelConfig(
            uvr=sherpa_onnx.OfflineSourceSeparationUvrModelConfig(
                model=str(MODELS / f"{separator}.onnx")),
            num_threads=2,
        )
    model = sherpa_onnx.OfflineSourceSeparation(
        sherpa_onnx.OfflineSourceSeparationConfig(model=model_config))
    began = time.time()
    total, block, margin = len(mix), RATE * block_seconds, RATE
    vocals = np.zeros((total, 2), np.int16)
    music = np.zeros((total, 2), np.int16)
    for begin in range(0, total, block):
        first = max(0, begin - margin)
        end = min(total, begin + block)
        n = min(total, end + margin) - first
        padded = ((n + 4095) // 4096 + 1) * 4096
        chunk = np.zeros((2, padded), np.float32)
        chunk[:, :n] = mix[first:first + n].T / 32768
        stems = model.process(RATE, chunk).stems
        for target, stem in ((vocals, stems[0]), (music, stems[1])):
            part = np.asarray(stem.data)[:, begin - first:end - first].T * 32768
            target[begin:end] = np.clip(np.round(part), -32768, 32767)
    SEPARATION_TIMES[separator] = SEPARATION_TIMES.get(separator, 0) + time.time() - began
    return vocals, music


def to_asr_input(stereo, folder, name):
    """16 kHz mono through ffmpeg, as the app does."""
    src, dst = folder / f"{name}-44k.wav", folder / f"{name}-16k.wav"
    write_wav(src, stereo, RATE, 2)
    subprocess.run(["ffmpeg", "-loglevel", "error", "-y", "-i", str(src),
                    "-ac", "1", "-ar", "16000", str(dst)], check=True)
    src.unlink()
    return read_wav(dst)[:, 0]


def recognizer(model):
    """Speech recognizers to compare. *-attn are Whisper exports with
    cross-attention outputs (export_whisper.py), which give token times."""
    def whisper(folder, prefix, timestamps=False):
        return sherpa_onnx.OfflineRecognizer.from_whisper(
            encoder=str(MODELS / folder / f"{prefix}-encoder.int8.onnx"),
            decoder=str(MODELS / folder / f"{prefix}-decoder.int8.onnx"),
            tokens=str(MODELS / folder / f"{prefix}-tokens.txt"),
            language="vi", task="transcribe", num_threads=4,
            enable_token_timestamps=timestamps)

    def zipformer(folder, encoder, decoder, joiner):
        return sherpa_onnx.OfflineRecognizer.from_transducer(
            encoder=str(MODELS / folder / encoder),
            decoder=str(MODELS / folder / decoder),
            joiner=str(MODELS / folder / joiner),
            tokens=str(MODELS / folder / "tokens.txt"), num_threads=4)

    if model == "whisper-base":
        return whisper(".", "base")
    if model == "whisper-base-attn":
        return whisper("base-attn", "base", timestamps=True)
    if model == "vietlyrics-small":
        return whisper("vietlyrics-small-attn", "small", timestamps=True)
    if model == "zipformer-vi":
        return zipformer("sherpa-onnx-zipformer-vi-int8-2025-04-20",
                         "encoder-epoch-12-avg-8.int8.onnx",
                         "decoder-epoch-12-avg-8.onnx",
                         "joiner-epoch-12-avg-8.int8.onnx")
    if model == "zipformer-en":
        return zipformer("sherpa-onnx-zipformer-en-2023-06-26",
                         "encoder-epoch-99-avg-1.int8.onnx",
                         "decoder-epoch-99-avg-1.onnx",
                         "joiner-epoch-99-avg-1.int8.onnx")
    if model == "zipformer-en-libriheavy":
        return zipformer("sherpa-onnx-zipformer-en-libriheavy-20230830-medium-punct-case",
                         "encoder-epoch-50-avg-15.int8.onnx",
                         "decoder-epoch-50-avg-15.onnx",
                         "joiner-epoch-50-avg-15.int8.onnx")
    if model in ("whisper-base.en", "whisper-tiny.en"):
        name = model.removeprefix("whisper-")
        return sherpa_onnx.OfflineRecognizer.from_whisper(
            encoder=str(MODELS / f"{name}-attn" / f"{name}-encoder.int8.onnx"),
            decoder=str(MODELS / f"{name}-attn" / f"{name}-decoder.int8.onnx"),
            tokens=str(MODELS / f"{name}-attn" / f"{name}-tokens.txt"),
            language="en", task="transcribe", num_threads=4,
            enable_token_timestamps=True)
    if model == "zipformer-vi-30m":
        return zipformer("sherpa-onnx-zipformer-vi-30M-int8-2026-02-09",
                         "encoder.int8.onnx", "decoder.onnx", "joiner.int8.onnx")
    raise SystemExit(f"unknown model {model}")


def words(result, start_ms):
    """Word start times from token timestamps, or None if the model gives
    none. Zipformer marks word starts with "▁"; Whisper with a space."""
    try:
        tokens, times = list(result.tokens), list(result.timestamps)
    except (UnicodeDecodeError, AttributeError):
        return None
    if not times or len(times) != len(tokens):
        return None
    out = []
    for token, t in zip(tokens, times):
        starts = token.startswith(("▁", " ")) or not out
        text = token.lstrip("▁ ")
        if starts:
            out.append([start_ms + round(t * 1000), text])
        else:
            out[-1][1] += text
    return [w for w in out if w[1]] or None


def quiet_frames(vocals44, count, quiet_rms=150):
    """Whether each 50 ms frame of the separated vocal, 44.1 kHz stereo, is
    quiet, measured on its mono mix: as _lyrics() does since it reads the
    vocal while the separator writes it. [count] is the 16 kHz length."""
    mono = vocals44.astype(np.float64).mean(axis=1)
    out = []
    for offset in range(0, count, 800):
        n = min(800, count - offset)
        a, b = offset * 44100 // 16000, (offset + n) * 44100 // 16000
        frame = mono[a:b]
        out.append(len(frame) == 0 or
                   math.sqrt(float(np.mean(frame * frame))) < quiet_rms)
    return out


def lyrics(rec, samples, tokens_per_second=None, pauses=None, quiet_rms=150,
           pause_ms=300, quiet=None):
    """Port of _lyrics(): 50 ms frames, RMS < 150 is quiet, a phrase ends
    after 300 ms of quiet or at 8 s, and phrases under 200 ms are dropped.
    With [pauses], quiet is measured on that track instead of [samples];
    [quiet] gives it per frame instead (see quiet_frames)."""
    pauses = samples if pauses is None else pauses
    lines, phrase = [], []
    start = silent = 0

    def decode():
        nonlocal phrase, silent
        length = len(phrase) - silent
        if length >= 3200:
            stream = rec.create_stream()
            if tokens_per_second:
                stream.set_option("max_tokens_per_second", str(tokens_per_second))
            stream.accept_waveform(16000, np.asarray(phrase[:length], np.float32))
            rec.decode_stream(stream)
            text = stream.result.text.strip()
            # As the app (tooShortToBeSung): one or two syllables are mostly
            # words heard in an instrumental intro or break.
            if len(text.split()) > 2:
                line = {"start": start // 16, "end": (start + length) // 16,
                        "text": text}
                timed = words(stream.result, start // 16)
                if timed:
                    line["words"] = timed
                # Mean token log-probability: how sure the model is, used to
                # tell which language's model fits a song.
                probs = list(getattr(stream.result, "ys_log_probs", []) or [])
                if probs:
                    line["conf"] = round(float(np.mean(probs)), 3)
                lines.append(line)
        phrase, silent = [], 0

    for offset in range(0, len(samples), 800):
        frame = samples[offset:offset + 800].astype(np.float64)
        if quiet is not None:
            is_quiet = quiet[offset // 800]
        else:
            probe = pauses[offset:offset + 800].astype(np.float64)
            is_quiet = math.sqrt(float(np.mean(probe * probe))) < quiet_rms
        if not is_quiet or phrase:
            if not phrase:
                start = offset
            phrase.extend((frame / 32768).tolist())
            silent = silent + len(frame) if is_quiet else 0
            if silent >= pause_ms * 16 or len(phrase) >= 128000:
                decode()
    decode()
    return lines


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--model", default="whisper-base")
    parser.add_argument("--input", choices=["vocals", "mix", "music"], default="vocals",
                        help="what Whisper hears; music measures vocals left in it")
    parser.add_argument("--separator", default="spleeter",
                        help="spleeter, or a UVR model file name in models/")
    parser.add_argument("--only", help="slug of one song")
    parser.add_argument("--songs", default="songs.json", help="song list")
    parser.add_argument("--pauses", choices=["vocals", "vocals44"],
                        help="find pauses on this track instead of the input; "
                        "vocals44: on the 44.1 kHz vocal, as the app does")
    parser.add_argument("--quiet-rms", type=int, default=150)
    parser.add_argument("--pause-ms", type=int, default=300)
    parser.add_argument("--tokens-per-second", type=int,
                        help="raise Whisper's cap of 6 tokens per second")
    args = parser.parse_args()
    sep = "" if args.separator == "spleeter" else f"-{args.separator}"
    name = f"{args.model}-{args.input}{sep}"
    if args.tokens_per_second:
        name += f"-tps{args.tokens_per_second}"
    if args.pauses:
        name += f"-pauses-{args.pauses}"
    if args.quiet_rms != 150 or args.pause_ms != 300:
        name += f"-q{args.quiet_rms}-p{args.pause_ms}"
    out = ROOT / "results" / name
    out.mkdir(parents=True, exist_ok=True)
    rec = recognizer(args.model)
    for song in json.load(open(ROOT / args.songs)):
        if args.only and song["slug"] != args.only:
            continue
        folder = ROOT / "data" / song["slug"]
        began = time.time()
        def track(stem):
            """16 kHz mono of the mix or a separated stem, cached."""
            tag = "" if stem == "mix" or args.separator == "spleeter" else f"-{args.separator}"
            path = folder / f"{stem}{tag}-16k.wav"
            if not path.exists():
                mix = read_wav(folder / "audio.wav")
                if stem == "mix":
                    to_asr_input(mix, folder, "mix")
                else:
                    vocals, music = separate(mix, args.separator)
                    to_asr_input(vocals, folder, f"vocals{tag}")
                    to_asr_input(music, folder, f"music{tag}")
            return read_wav(path)[:, 0]

        samples = track(args.input)
        quiet = None
        if args.pauses == "vocals44":
            path = folder / "vocals-44k.wav"
            if not path.exists():
                vocals, _ = separate(read_wav(folder / "audio.wav"))
                write_wav(path, vocals, RATE, 2)
            quiet = quiet_frames(read_wav(path), len(samples), args.quiet_rms)
        pauses = track(args.pauses) if args.pauses == "vocals" else None
        if pauses is not None:
            n = min(len(pauses), len(samples))
            pauses, samples = pauses[:n], samples[:n]
        lines = lyrics(rec, samples, args.tokens_per_second, pauses,
                       args.quiet_rms, args.pause_ms, quiet)
        (out / f"{song['slug']}.json").write_text(
            json.dumps(lines, ensure_ascii=False, indent=1), encoding="utf-8")
        print(f"{song['slug']:24} {len(lines):3} lines  {time.time() - began:5.1f}s")
    for separator, seconds in SEPARATION_TIMES.items():
        print(f"separation {separator}: {seconds:.1f}s")


if __name__ == "__main__":
    main()
