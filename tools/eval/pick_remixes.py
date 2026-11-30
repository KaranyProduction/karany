"""One-off helper: build songs_remix.json. For each candidate remix, find an
LRCLIB entry for the remix (reference timing), a YouTube upload of the same
length, and the original song's lyrics on LRCLIB (what a user would paste)."""
import json, re, subprocess, sys, unicodedata, urllib.parse, urllib.request

CANDIDATES = [
    "See Tình remix", "Cắt Đôi Nỗi Sầu remix", "Có Chắc Yêu Là Đây remix",
    "Cơn Mưa Ngang Qua remix", "Muộn Rồi Mà Sao Còn remix", "Hoa Cỏ Lau remix",
    "Như Gió Với Mây remix", "Thê Lương remix", "Đế Vương remix",
    "Thuyền Quyên remix", "Hoa Nở Không Màu remix", "Sầu Tương Tư remix",
    "Ánh Sao Và Bầu Trời remix", "Waiting For You remix", "Nàng Thơ remix",
    "Kẹo Bông Gòn remix", "Hoa Cưới remix", "Chạy Ngay Đi remix",
    "Hãy Trao Cho Anh remix", "See Tình speed up", "Bông Hoa Đẹp Nhất remix",
    "Ghé Qua remix", "Yêu Đơn Phương Là Gì remix", "Ngày Đầu Tiên remix",
    "Vì Mẹ Anh Bắt Chia Tay remix", "Lạc Trôi remix", "Hai Triệu Năm remix",
]
REMIX = re.compile(r"remix|vinahouse|speed|sped|edm|house|mix", re.I)
NOT_AUDIO = re.compile(r"karaoke|beat|instrumental|tone|live|cover|reaction|"
                       r"hour|playlist|liên khúc|lk |mashup|nonstop", re.I)


def get(url):
    req = urllib.request.Request(url, headers={"User-Agent": "karaoke-eval/0.1"})
    return json.load(urllib.request.urlopen(req))


def lrclib(q):
    return get("https://lrclib.net/api/search?" + urllib.parse.urlencode({"q": q}))


def youtube(q):
    out = subprocess.run(["yt-dlp", "--flat-playlist", "--dump-json", "--no-warnings",
                          f"ytsearch15:{q}"], capture_output=True, text=True)
    return [json.loads(l) for l in out.stdout.splitlines()]


def base_title(name):
    name = re.sub(r"[\(\[][^)\]]*[\)\]]", " ", name)
    name = re.sub(r"\s-\s.*$", " ", name)
    return re.sub(REMIX, " ", name).strip()


chosen, seen = [], set()
for q in CANDIDATES:
    remixes = [r for r in lrclib(q) if r.get("syncedLyrics") and REMIX.search(r["trackName"])]
    vids = [v for v in youtube(q) if v.get("duration") and REMIX.search(v.get("title", ""))
            and not NOT_AUDIO.search(v.get("title", ""))]
    pairs = sorted(((abs(v["duration"] - r["duration"]), r, v) for r in remixes for v in vids),
                   key=lambda p: p[0])
    if not pairs or pairs[0][0] > 1.0:
        print(f"-- {q}: no remix match", file=sys.stderr)
        continue
    _, r, v = pairs[0]
    title = base_title(r["trackName"])
    originals = [o for o in lrclib(title)
                 if o.get("plainLyrics") and not REMIX.search(o["trackName"] + (o.get("albumName") or ""))
                 and base_title(o["trackName"]).lower() == title.lower()]
    if not originals or title.lower() in seen:
        print(f"-- {q}: no original lyrics", file=sys.stderr)
        continue
    seen.add(title.lower())
    o = originals[0]
    plain = unicodedata.normalize("NFD", q.replace("đ", "d").replace("Đ", "D"))
    plain = "".join(c for c in plain if not unicodedata.combining(c)).lower()
    slug = re.sub(r"[^a-z0-9]+", "-", plain).strip("-")
    print(f"{q:28} lrclib={r['id']} {r['duration']}s yt={v['id']} {v['duration']}s "
          f"orig={o['id']} | {v['title'][:45]}")
    chosen.append({"slug": slug, "genre": "remix", "artist": r["artistName"],
                   "title": r["trackName"], "lrclib": r["id"], "youtube": v["id"],
                   "duration": r["duration"], "original_lrclib": o["id"]})
json.dump(chosen, open("songs_remix.json", "w"), ensure_ascii=False, indent=2)
print(len(chosen), "remixes")
