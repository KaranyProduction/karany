# Bộ đo chất lượng nhận lời

Chạy luồng nhận lời của app trên Mac với 10 bài tiếng Việt, rồi so với lời chuẩn có mốc thời gian từ [LRCLIB](https://lrclib.net). Dùng bộ đo này trước khi đổi model, ngưỡng cắt câu hay thuật toán căn lời.

## Cài đặt (một lần)

```sh
brew install ffmpeg yt-dlp uv
cd tools/eval
uv venv --python 3.12 .venv
uv pip install --python .venv/bin/python sherpa-onnx==2.0.3 numpy
.venv/bin/python fetch_dataset.py                    # bài gốc → data/ (không đưa vào git)
.venv/bin/python fetch_dataset.py songs_remix.json   # bộ remix
```

Model nằm trong `models/`, cùng file và checksum với app (xem `_assets` trong `lib/karaoke_engine.dart`).

## Chạy

```sh
cd tools/eval
.venv/bin/python transcribe.py --model zipformer-vi-30m --input mix --pauses vocals44   # cấu hình app đang dùng
cd ../..
dart run tools/eval/evaluate.dart tools/eval/results/whisper-base-mix-pauses-vocals
```

Với bộ remix, thêm `--songs songs_remix.json` vào cả hai lệnh. Các tùy chọn của `evaluate.dart`:
- `--lyrics original`: căn lời bài gốc vào bản remix, đúng như người dùng làm.
- `--lyrics original-once` / `reference-once`: mỗi câu lặp chỉ giữ một lần, giống trang lời ghi "ĐK x2".
- `--jump`, `--skip`: mức phạt khi căn lời nhảy lùi (điệp khúc lặp) hoặc nhảy tới (bỏ đoạn).

Từ khi app cho hát trong lúc đang xử lý, bước nhận lời đọc giọng đã tách ngay khi Spleeter đang ghi, nên khoảng lặng được dò trên bản 44,1 kHz stereo (gộp mono) thay vì bản 16 kHz do FFmpeg chuyển (`--pauses vocals44`, so với `--pauses vocals` trước đây). Hai cách đánh dấu khoảng lặng giống nhau ở hơn 99% khung 50 ms. Trên bộ đo, kết quả gần như không đổi: bài gốc SER 35,1% → 35,3%, câu lệch ≤1 giây 69,2% → 68,9%; remix SER 41,2% → 42,2%, câu lệch ≤1 giây 92,3% → 93,0%; lời tự tìm và căn (`auto_lyrics.dart`) giữ nguyên 55,8% câu lệch ≤1 giây.

`transcribe.py` làm đúng các bước của app: tách giọng theo khối 10 giây như `lib/separator.dart`, cắt câu theo khoảng lặng như `_lyrics()` trong `lib/karaoke_engine.dart`. Sửa pipeline trong app thì sửa cả ở đây. `evaluate.dart` gọi thẳng `lib/lyrics_align.dart` của app.

Chỉ số:
- **SER**: tỷ lệ âm tiết nhận sai so với lời chuẩn. **SER-kd**: tính khi bỏ dấu.
- **khớp**: tỷ lệ âm tiết của lời chuẩn được căn vào một âm tiết nhận đúng.
- **|lệch|, ≤0.5s, ≤1s, ≤2s**: với mỗi câu trong lời chuẩn, tìm câu hiện ra có cùng lời gần nhất và đo độ lệch đầu câu. Cách chấm này đúng cả khi điệp khúc lặp.
- **thừa**: tỷ lệ câu hiện ra mà lời chuẩn không có câu cùng lời trong ±3 giây.

## Bộ bài

`songs_remix.json` gồm 6 bản remix (Cukak, TiLo, KOV, Vinahouse, H2O, Onionn, Triple D…), có lời đồng bộ của đúng bản remix trên LRCLIB, video cùng người remix và cùng thời lượng, kèm lời bài gốc (`original.txt`). `pick_remixes.py` là script đã dùng để chọn; nhớ kiểm tra tên người remix ở hai bên trùng nhau. Đã loại "Chạy Ngay Đi (Onionn)", "Cơn Mưa Ngang Qua (Remix 2022)" và "Hoa Cưới (DJ Bibo)": dù cùng thời lượng, lời đồng bộ trên LRCLIB lệch 19–62 giây so với video (bản cắt khác), nên không dùng làm đáp án được. Sau đó loại thêm "Có Chắc Yêu Là Đây" và "Thuyền Quyên": lời trên LRCLIB chỉ ghi "Remix" chung chung và, ngay cả khi căn chính lời đó, vẫn lệch đều 23 giây và 2,4 giây so với video (bản KOV và H2O), tức là của bản remix khác.

`songs.json` gồm ballad, pop, rap, rap kèm hát, song ca nam nữ và bài nhiều giọng. Mỗi bài dùng bản YouTube dài bằng bản lời trên LRCLIB (lệch ≤ 1 giây). Các bản remix, live, cover và instrumental đã bị loại vì thời gian không khớp. `pick_songs.py` là script đã dùng để chọn.

## Kết quả (2026-11-29, Whisper Base int8, 617 câu)

| Cấu hình | SER | khớp | \|lệch\| | ≤1s | ≤2s |
|---|---|---|---|---|---|
| Giọng đã tách (app cũ) | 78,2% | 31,1% | 1,31s | 41,8% | 60,6% |
| Giọng đã tách, giới hạn 30 token/giây | 97,5% | 29,7% | 1,26s | 43,3% | 58,2% |
| Bản nhạc gốc | 71,9% | 38,8% | 1,23s | 42,6% | 61,9% |
| **Bản nhạc gốc, tìm khoảng lặng trên giọng đã tách (app hiện tại)** | **70,3%** | **40,7%** | **0,96s** | **52,4%** | **73,7%** |

Ghi chú:
- Nâng giới hạn 6 token/giây của Whisper làm tăng lỗi, vì Whisper lặp lại chữ bịa nhiều hơn.
- Ngưỡng im lặng 400, 800 hay 1500 và khoảng lặng 200 ms chỉ đổi kết quả vài phần trăm, nằm trong mức nhiễu.
- Model Whisper hiện tại không có token timestamp vì export thiếu attention output. Mốc trong câu được ước lượng bằng cách rải đều âm tiết trong mỗi đoạn.
- "Ghen" kém nhất (≤1s chỉ 9%): Whisper bịa `*Song*` gần như suốt bài.

## Kết quả remix và căn lời theo cấu trúc (2026-11-29)

Cấu hình app: bản nhạc gốc vào Whisper, tìm khoảng lặng trên giọng đã tách. Các cột: SER, khớp, ≤1s, ≤2s, thừa.

| Tình huống | Căn một chiều (cũ) | Cho nhảy lùi, hai giai đoạn (mới) |
|---|---|---|
| Bài gốc, lời đủ | 70,3% · 40,7% · 54,1% · 75,2% · 14,7% | 70,3% · 40,6% · 54,1% · 75,2% · 15,3% |
| Bài gốc, ĐK ghi 1 lần | 36,0% / 50,7% (≤1s / ≤2s) | **42,6% / 58,0%** |
| Remix + lời gốc | 81,9% · 24,3% · 22,3% · 27,7% · 68,5% | 22,5% / 27,7% |
| Remix + lời gốc, ĐK ghi 1 lần | 13,8% / 16,9% | **16,8% / 20,4%** |
| Remix, biết trước đúng cấu trúc | 33,7% / 40,7% | (giới hạn trên với nhận dạng hiện tại) |

Kết luận:
- Lời gốc trên LRCLIB đã ghi đủ các đoạn lặp, và bản remix thường giữ gần nguyên cấu trúc. Nhảy lùi giúp khi lời chỉ ghi điệp khúc một lần.
- Nhảy tới để bỏ đoạn làm mất câu thật có hát (≤2s giảm từ 75% xuống 45–54%), nên đang tắt.
- Nút thắt với remix là nhận dạng: Whisper sai 82% âm tiết, và đưa giọng tách bằng Spleeter vào còn tệ hơn (91%). Ngay cả khi biết trước đúng cấu trúc, chỉ 41% câu lệch ≤2 giây. Bước tiếp theo là tách giọng tốt hơn (UVR MDX-Net) và model nhận dạng tốt hơn.

Bảng trên đo với 11 bài, trước khi loại 3 bài có đáp án lệch. Với 8 bài còn lại, căn lời gốc cho ≤1s 36,6% và ≤2s 44,3%.

## Dùng lời đồng bộ có sẵn (2026-11-29)

`dart run tools/eval/evaluate_synced.dart <results dir> [--songs file]` kiểm tra `fitSyncedLyrics()`. Hàm này căn chữ của lời đồng bộ vào bản nhạc, chỉ lấy những câu khớp được chữ, rồi kiểm tra mốc LRCLIB có khớp với chúng sau một độ lệch cố định hay không.

| Tình huống | Bài gốc (10) | Remix (8) |
|---|---|---|
| A. Lời đồng bộ đúng bản | nhận 8/10 · ≤1s 86,2% · ≤2s 90,0% | nhận 5/8 · ≤1s 66,6% · ≤2s 69,8% |
| B. Đúng bản nhưng lệch 7 giây | nhận 8/10 · ≤1s 63,7% · ≤2s 90,0% | nhận 5/8 · ≤1s 66,6% · ≤2s 69,8% |
| C. Remix + mốc của bài gốc | — | nhận 1/7 (không làm kém đi) |
| Chỉ căn lời (so sánh) | ≤1s 54,1% · ≤2s 75,2% | ≤1s 36,6% · ≤2s 44,3% |

Những bài không được nhận thì quay về căn lời. Độ lệch dưới 1,2 giây được coi là nhiễu và làm tròn về 0. Ba bài remix có đáp án lệch ở trên đều bị từ chối đúng.

## So sánh model nhận dạng (2026-11-29)

`transcribe.py --model …` với cấu hình app (bản nhạc gốc, tìm khoảng lặng trên giọng tách bằng Spleeter). `export_whisper.py` export Whisper kèm cross-attention để có mốc theo từng token. Bộ remix gồm 6 bài.

| Model | Bài gốc: SER / ≤1s / ≤2s | Remix + lời gốc: SER / ≤1s / ≤2s | Kích thước | Thời gian trên Mac |
|---|---|---|---|---|
| Whisper base (cũ) | 70,3% / 54,1% / 75,2% | 75,7% / 61,4% / 72,8% | 160 MB | ~7 giây/bài |
| Whisper base + mốc token | 70,3% / 57,4% / 77,1% | — | 160 MB | ~7 giây/bài |
| VietLyrics Whisper-small | 49,0% / 61,1% / 80,9% | — | 375 MB | ~15 giây/bài |
| Zipformer-vi 2025-04-20 (Apache-2.0) | 43,6% / 64,5% / 84,3% | — | 74 MB | ~1,5 giây/bài |
| **Zipformer-vi 30M 2026-02-09** | **35,1% / 69,2% / 88,7%** | **41,2% / 81,6% / 83,1%** | **66 MB** | **~1,2 giây/bài** |

Ô "—" là cấu hình chỉ đo trên bộ remix 8 bài cũ (khi đó Zipformer 30M cũng dẫn đầu). Với Zipformer 30M, lời đồng bộ đúng bản được nhận 10/10 bài gốc và 6/6 remix (remix: 100% câu lệch ≤1s), lời sai bản bị từ chối 5/5. Đưa giọng đã tách (Spleeter, UVR 9482, Voc_FT) vào thay bản nhạc gốc không cải thiện thời gian.

VietLyrics Whisper-small (Apache-2.0) đôi khi bỏ qua nguyên câu đầu của đoạn. Zipformer 30M (hynt/Zipformer-30M-RNNT-6000h) có license **CC BY-NC-ND 4.0**: chỉ dùng cá nhân, phi thương mại. Nếu cần thương mại thì dùng bản Zipformer-vi 2025-04-20 (Apache-2.0).

## Tách giọng: Spleeter và UVR MDX-Net (2026-11-29)

`run_separators.sh` chạy 5 model tách giọng trên bộ remix. `sdr.py` so beat tách ra với beat chính thức. Beat lấy từ video karaoke trên YouTube, nên phải căn thời gian bằng tương quan chéo, và chỉ giữ bài có tương quan ≥ 0,4 với bản gốc: 3/9 bài đạt, các bài khác là beat làm lại hoặc đã hạ tông. Chỉ số là SI-SDR ở 16 kHz mono, càng cao càng sạch.

| Model | SI-SDR TB (3 bài) | Thời gian trên Mac M4 Pro, 2 luồng (RTF) | RAM đỉnh |
|---|---|---|---|
| Spleeter fp16 (app) | 8,6 dB | 0,03 | 685 MB |
| UVR_MDXNET_9482 | 8,5 dB | 0,38 | 2,5 GB |
| UVR_MDXNET_KARA_2 | 7,5 dB | 0,87 | — |
| UVR-MDX-NET-Inst_HQ_4 | 9,2 dB | 1,07 | 4,7 GB (khối 2 giây: 2,3 GB) |
| UVR-MDX-NET-Voc_FT | 9,1 dB | 1,29 | — |

Kết luận: UVR không đáng dùng trên điện thoại lúc này. Bản tốt nhất chỉ hơn Spleeter 0,6 dB trên 3 bài, chậm hơn 37 lần, cần vài GB RAM, và bị Android kill trên emulator 2 GB khi thử trong app. App giữ Spleeter. Ghi chú thêm:
- Model "Inst" và "KARA" đoán beat, và sherpa-onnx trả beat ở stem đầu tiên (gắn nhãn vocals). `sdr.py` có danh sách `SWAPPED` cho các model này.
- Chỉ số "giọng sót" đo bằng cách cho Whisper nghe beat không phân biệt được các model (0,8–3% âm tiết khớp, ngang mức nhiễu).
- Giọng tách bằng UVR cũng không cải thiện căn lời khi dùng Zipformer.

## Tự tìm lời trên mạng (2026-11-29)

`dart run tools/eval/auto_lyrics.dart tools/eval/results/zipformer-vi-30m-mix-pauses-vocals heard` làm đúng như app: tra LRCLIB bằng tiêu đề video (gom kết quả của mọi cách viết tiêu đề), căn từng kết quả với lời nhận dạng, rồi chọn kết quả phủ nhiều âm tiết nhận dạng nhất (`heardMatched`).

- Chọn đúng bài 16/16. Bài đúng được 41–96% điểm, ghép nhầm sang kết quả của bài khác được tối đa 22%. App chỉ tự áp dụng khi điểm từ 30% trở lên.
- Chấm theo tỷ lệ âm tiết của lời được khớp (`matched`) thì chọn sai các bản lời thiếu câu, ví dụ "Ngày Mai Em Đi (Touliver Mix)".
- Câu hiện đúng chữ và lệch ≤1 giây, trên 889 câu: lời nhận dạng thô 3,1%; lời tự tìm và căn 82,5% (9 bài dùng mốc có sẵn của LRCLIB).

Khi nhiều kết quả có điểm chênh nhau ≤3% (cùng một lời, đăng nhiều lần), app ưu tiên bản có mốc thời gian khớp bài và qua bước kiểm tra. Nhờ vậy, tỷ lệ câu đúng chữ và lệch ≤1s tăng từ 82,5% lên 88,9%, với 15/16 bài dùng mốc có sẵn. Con số này có phần lạc quan, vì đáp án cũng lấy từ LRCLIB. Đánh đổi là lời của bản có mốc đôi khi chép sai chữ, trong khi lời bài gốc chép đúng.

## Mốc thời gian theo chữ (2026-11-29)

LRCLIB không có bài tiếng Việt nào kèm mốc theo chữ (Enhanced LRC), nên không đo trực tiếp được. Thay vào đó, `dump_words.dart` và `word_onsets.py` đo khoảng cách từ mốc của mỗi âm tiết tới điểm tiếng hát bắt đầu gần nhất (onset) trên giọng đã tách. Bộ dò lấy các onset mạnh nhất, khoảng 3 điểm mỗi giây. Kết quả, tỷ lệ âm tiết lệch ≤100 ms so với một onset:

| Cách tính mốc âm tiết | ≤100 ms |
|---|---|
| Từ phép căn lời (mốc chữ của Zipformer), app dùng | 78,7% |
| Rải đều trong câu | 69,0% |
| Ngẫu nhiên trong câu | 67,8% |

Mốc chữ sát tiếng hát hơn cách rải đều. Rải đều gần như không hơn ngẫu nhiên. Đây là phép đo gián tiếp; độ lệch thật cần kiểm tra bằng mắt và tai trên máy thật.

## Tiếng Anh (2026-11-29)

`songs_en.json` gồm 9 bài: pop, ballad, rap, song ca, EDM, funk. Đã loại "Perfect" vì lời đồng bộ lệch đều 17,5 giây so với video. Có thể dựng lại bằng `SONGS=en pick_songs.py` rồi `fetch_dataset.py songs_en.json`; `run_english.sh` chạy các model.

| Model (cấu hình app) | SER | ≤1s | ≤2s |
|---|---|---|---|
| Zipformer-vi 30M (nghe bài tiếng Anh) | 98,7% | 8,2% | 12,8% |
| **Zipformer-en 2023-06-26 (Apache-2.0, ~70 MB)** | 65,2% | **70,5%** | **77,6%** |
| Zipformer-en libriheavy medium | 65,9% | 68,2% | 76,4% |
| Whisper base.en kèm attention | 48,8% | 61,5% | 72,0% |
| Whisper tiny.en kèm attention | 54,8% | 68,1% | 78,3% |

Nhận biết ngôn ngữ không cần model riêng. App chạy Zipformer-vi trước, tính độ tự tin trung bình (log-xác suất token, có trọng số theo số từ). Bài Việt được −0,15 đến −0,61, bài Anh −0,64 đến −0,86. Nếu dưới −0,45, app chạy thêm Zipformer-en và chọn tiếng Anh khi (độ tự tin Anh − độ tự tin Việt) > −0,05. Hiệu số này với bài Anh là −0,01 đến +0,39, với bài Việt là −0,47 đến −0,10. Kết quả: đúng 25/25 bài.

Với tiếng Anh, lời của bài khác (nhất là lời rap rất dài) có thể phủ tới 30% chữ nhận dạng nhờ các từ phổ biến. Vì vậy app còn yêu cầu ≥20% lời được khớp: lời đúng bài 25–94%, lời bài khác tối đa 13%. Trên 25 bài, tự tìm lời chọn đúng 25/25 và câu đúng chữ, lệch ≤1s đạt 88,9% (lời nhận dạng thô 2,8%).

