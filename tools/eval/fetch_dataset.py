"""Downloads the evaluation songs listed in a song list into data/<slug>/:
audio from YouTube (yt-dlp), line-synced lyrics of that exact version from
LRCLIB (lyrics.lrc), and for remixes the original song's lyrics, which is what
a user would paste (original.txt).

The audio and lyrics are copyrighted, so data/ stays out of git. Run:
    .venv/bin/python fetch_dataset.py                    # songs.json
    .venv/bin/python fetch_dataset.py songs_remix.json
"""
import json, pathlib, subprocess, sys, urllib.request

ROOT = pathlib.Path(__file__).parent
DATA = ROOT / "data"


def lrclib(lrclib_id):
    req = urllib.request.Request(f"https://lrclib.net/api/get/{lrclib_id}",
                                 headers={"User-Agent": "karaoke-eval/0.1"})
    return json.load(urllib.request.urlopen(req))


songs = sys.argv[1] if len(sys.argv) > 1 else "songs.json"
for song in json.load(open(ROOT / songs)):
    folder = DATA / song["slug"]
    folder.mkdir(parents=True, exist_ok=True)
    lrc = folder / "lyrics.lrc"
    if not lrc.exists():
        lrc.write_text(lrclib(song["lrclib"])["syncedLyrics"], encoding="utf-8")
    original = folder / "original.txt"
    if "original_lrclib" in song and not original.exists():
        entry = lrclib(song["original_lrclib"])
        original.write_text(entry["plainLyrics"], encoding="utf-8")
        # The original's timing, to test that a mismatched version is caught.
        if entry.get("syncedLyrics"):
            (folder / "original.lrc").write_text(entry["syncedLyrics"],
                                                 encoding="utf-8")
    audio = folder / "audio.wav"
    if not audio.exists():
        subprocess.run(["yt-dlp", "-q", "--no-warnings", "-f", "bestaudio",
                        "-o", str(folder / "source.%(ext)s"),
                        f"https://www.youtube.com/watch?v={song['youtube']}"], check=True)
        source = next(folder.glob("source.*"))
        # Same input the app gives the separator: 44.1 kHz stereo.
        subprocess.run(["ffmpeg", "-loglevel", "error", "-y", "-i", str(source),
                        "-ac", "2", "-ar", "44100", str(audio)], check=True)
        source.unlink()
    print(f"{song['slug']:24} ok")
