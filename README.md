<p align="center"><img src="docs/icon.png" width="112" alt="Karany"></p>

<h1 align="center">Karany</h1>

<p align="center">Karaoke cho mọi bài hát, kể cả remix và bản phối lại.<br>
<a href="https://karanyproduction.github.io/karany/">Trang web</a> ·
<a href="https://github.com/KaranyProduction/karany/releases/latest/download/karany.apk">Tải APK</a></p>

Karany là app Android tạo karaoke ngay trên điện thoại. App tách giọng hát khỏi nhạc nền, nhận dạng lời, tìm lời chuẩn trên LRCLIB rồi căn theo giọng hát, và chạy chữ theo từng âm tiết khi bạn hát. Trọng tâm là các bản remix và bản phối lại, những bài thường không có bản karaoke.

## Tính năng

- Tách beat và giọng trên máy bằng Spleeter, không gửi bài hát đi đâu.
- Nhận dạng lời tiếng Việt và tiếng Anh bằng Zipformer (sherpa-onnx); tự tìm lời trên LRCLIB và căn theo giọng hát, kể cả khi remix lặp hay cắt đoạn.
- Chạy chữ theo từng âm tiết, hai dòng cố định, đếm ngược sau đoạn dạo nhạc.
- Hát sau vài giây: phần còn lại của bài được xử lý trong lúc hát.
- Nguồn nhạc: nhạc trên máy, file chọn tay, tìm kiếm hoặc link YouTube. Video karaoke có sẵn được phát thẳng bằng trình phát nhúng của YouTube.
- Bài đã tạo được lưu lại để mở lại ngay, cả khi offline.

## Cài đặt

Tải `karany.apk` ở [trang Releases](https://github.com/KaranyProduction/karany/releases/latest) rồi mở file để cài. Cần Android 7.0 trở lên, máy ARM64. Lần đầu tạo karaoke, app tải các model xử lý (khoảng 75 MB, thêm 70 MB khi gặp bài tiếng Anh đầu tiên).

## Build từ mã nguồn

Cần Flutter 3.50 và JDK 21 (như JDK đi kèm Android Studio).

```sh
flutter pub get
flutter build apk --release
```

Không có khóa ký, bản release được ký bằng khóa debug. Để ký bằng khóa riêng, tạo `android/key.properties` (đã nằm trong `.gitignore`):

```properties
storeFile=/đường/dẫn/tới/khóa.jks
storePassword=...
keyAlias=...
keyPassword=...
```

Bản phát hành chính thức được build bằng GitHub Actions (`.github/workflows/release.yml`) khi có tag `v*`.

Tài liệu kỹ thuật và kết quả đo chất lượng nằm trong [`ROADMAP.md`](ROADMAP.md) và [`tools/eval/README.md`](tools/eval/README.md).

## Giấy phép và ghi nguồn

Karany được phát hành theo [GNU General Public License v3.0](LICENSE).

App sử dụng hoặc tải về các thành phần sau, mỗi thành phần theo giấy phép riêng:

| Thành phần | Dùng để | Giấy phép |
|---|---|---|
| [Zipformer-30M-RNNT-6000h](https://huggingface.co/hynt/Zipformer-30M-RNNT-6000h) của Thien Hy Nguyen (hynt), bản ONNX của sherpa-onnx | Nhận lời tiếng Việt | [CC BY-NC-ND 4.0](https://creativecommons.org/licenses/by-nc-nd/4.0/): chỉ dùng phi thương mại; tải nguyên bản từ nơi gốc |
| [Zipformer-en 2023-06-26](https://k2-fsa.github.io/sherpa/onnx/pretrained_models/offline-transducer/zipformer-transducer-models.html) (k2-fsa / icefall) | Nhận lời tiếng Anh | Apache 2.0 |
| [Spleeter](https://github.com/deezer/spleeter) 2-stems của Deezer, bản ONNX của sherpa-onnx | Tách giọng và nhạc nền | MIT |
| [sherpa-onnx](https://github.com/k2-fsa/sherpa-onnx) | Chạy các model trên | Apache 2.0 |
| [NewPipeExtractor](https://github.com/TeamNewPipe/NewPipeExtractor) | Tìm kiếm và tải audio YouTube | GPLv3 |
| [FFmpegKit](https://github.com/antonkarpenko/ffmpeg-kit) / [FFmpeg](https://ffmpeg.org) | Giải mã và nén audio | LGPL 3.0 |
| [just_audio](https://pub.dev/packages/just_audio), [webview_flutter](https://pub.dev/packages/webview_flutter) và các package Flutter khác | Phát nhạc, giao diện | MIT / BSD (xem trong app: Giới thiệu → Giấy phép mã nguồn mở) |
| [LRCLIB](https://lrclib.net) | Tra lời bài hát | Dịch vụ miễn phí; app chỉ gửi tên bài |

Các model được lưu nguyên bản ở bản phát hành [models-v1](https://github.com/KaranyProduction/karany/releases/tag/models-v1) để app tải nhanh và ổn định; app kiểm tra SHA-256 từng file và quay về nơi gốc trên Hugging Face nếu bản lưu lỗi. Karany là app miễn phí, phi thương mại, không có quảng cáo hay thu phí.

Karany không liên kết với YouTube hay Google. Tính năng YouTube dùng API không chính thức và có thể ngừng hoạt động khi YouTube thay đổi. Hãy tôn trọng bản quyền và điều khoản của các dịch vụ bạn dùng.
