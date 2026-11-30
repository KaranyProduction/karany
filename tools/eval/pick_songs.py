"""One-off helper: find an LRCLIB entry and a YouTube upload of the same
length for each song, and freeze both IDs into songs.json, or with
SONGS=en into songs_en.json."""
import json, subprocess, sys, urllib.parse, urllib.request

import os
SONGS_VI = [
    ("ngay-mai-em-di", "ballad", "Lê Hiếu", "Ngày Mai Em Đi"),
    ("thang-tu", "ballad", "Hà Anh Tuấn", "Tháng Tư Là Lời Nói Dối Của Em"),
    ("noi-nay-co-anh", "pop", "Sơn Tùng M-TP", "Nơi Này Có Anh"),
    ("cat-doi-noi-sau", "pop", "Tăng Duy Tân", "Cắt Đôi Nỗi Sầu"),
    ("hai-trieu-nam", "rap", "Đen", "Hai Triệu Năm"),
    ("bigcityboi", "rap", "Binz", "Bigcityboi"),
    ("mang-tien-ve", "rap+hát", "Đen Nguyên Thảo", "Mang Tiền Về Cho Mẹ"),
    ("thang-dien", "song ca", "JustaTee Phương Ly", "Thằng Điên"),
    ("nguoi-la-oi", "nhiều giọng", "Karik Orange Superbrothers", "Người Lạ Ơi"),
    ("co-hen-voi-thanh-xuan", "nhóm", "Monstar", "Có Hẹn Với Thanh Xuân"),
]

def lrclib(artist, title):
    q = urllib.parse.urlencode({"q": f"{title} {artist}"})
    req = urllib.request.Request(f"https://lrclib.net/api/search?{q}",
                                 headers={"User-Agent": "karaoke-eval/0.1"})
    rows = json.load(urllib.request.urlopen(req))
    return [r for r in rows if r.get("syncedLyrics")]

def youtube(artist, title):
    out = subprocess.run(["yt-dlp", "--flat-playlist", "--dump-json", "--no-warnings",
                          f"ytsearch10:{artist} {title}"], capture_output=True, text=True)
    return [json.loads(l) for l in out.stdout.splitlines()]

SONGS_EN = [
    ("shape-of-you", "pop", "Ed Sheeran", "Shape of You"),
    ("someone-like-you", "ballad", "Adele", "Someone Like You"),
    ("blinding-lights", "synth-pop", "The Weeknd", "Blinding Lights"),
    ("lose-yourself", "rap", "Eminem", "Lose Yourself"),
    ("shallow", "song ca", "Lady Gaga Bradley Cooper", "Shallow"),
    ("faded", "edm", "Alan Walker", "Faded"),
    ("perfect", "ballad", "Ed Sheeran", "Perfect"),
    ("bad-guy", "pop", "Billie Eilish", "bad guy"),
    ("closer", "edm", "The Chainsmokers Halsey", "Closer"),
    ("uptown-funk", "funk", "Mark Ronson Bruno Mars", "Uptown Funk"),
]
LANGUAGE = os.environ.get("SONGS", "vi")
SONGS = SONGS_EN if LANGUAGE == "en" else SONGS_VI
OUTPUT = "songs_en.json" if LANGUAGE == "en" else "songs.json"

# Versions whose audio or timing differs from the studio recording.
BAD = ("instrumental", "beat", "karaoke", "mashup", "remix", " mix", "live",
       "cover", "speed", "slowed", "lofi", "lo-fi", "behind", "acoustic", "piano",
       "guitar", "edm", "dj ", "reaction", "tone", "1 hour", "8d")

def clean(name):
    n = name.lower()
    return not any(b in n for b in BAD)

result = []
for slug, genre, artist, title in SONGS:
    lyr = [l for l in lrclib(artist, title) if clean(l["trackName"] + " " + (l.get("albumName") or ""))]
    vids = [v for v in youtube(artist, title) if clean(v.get("title", ""))]
    best = None
    for l in lyr:
        for v in vids:
            if not v.get("duration") or not l.get("duration"):
                continue
            gap = abs(v["duration"] - l["duration"])
            if best is None or gap < best[0]:
                best = (gap, l, v)
    if best is None or best[0] > 3:
        print(f"!! {slug}: no match within 3 s ({best[0] if best else '-'})", file=sys.stderr)
        continue
    gap, l, v = best
    print(f"{slug:24} lrclib={l['id']} {l['duration']}s  yt={v['id']} {v['duration']}s  {v['title'][:50]}")
    result.append({"slug": slug, "genre": genre, "artist": l["artistName"],
                   "title": l["trackName"], "lrclib": l["id"], "youtube": v["id"],
                   "duration": l["duration"]})
json.dump(result, open(OUTPUT, "w"), ensure_ascii=False, indent=2)
