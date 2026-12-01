# Karany

Karany (trước đây là Karaoke Anything) hướng tới việc tạo bản karaoke trên thiết bị. App tách bài hát thành nhạc nền và giọng hát, dùng track giọng hát để nhận diện lời, rồi hiển thị lời theo thời gian khi phát nhạc nền.

## Luồng Android đã triển khai

Chọn bài từ thư viện rồi bấm **Tạo karaoke**, hoặc mở **Chọn file audio**. Lần đầu dùng, app tải model về bộ nhớ riêng (Spleeter 2-stem FP16 để tách giọng, Zipformer-vi 30M để nhận lời), kiểm tra SHA-256 rồi xử lý audio ngay trên máy.

FFmpeg giải mã file thành PCM stereo 44,1 kHz. App tách hai track theo khối 20 giây, có 1 giây ngữ cảnh mỗi bên. Trong lúc tách, bản nhạc gốc được chuyển sang mono 16 kHz, và bước nhận lời chạy song song: mỗi câu được nhận ngay khi giọng của câu đó đã tách xong. Sau khi tách, hai track được nén AAC 192 kbps (khoảng 1,4 MB/phút). Câu được cắt theo khoảng lặng trên giọng đã tách, và mỗi câu lưu mốc đầu, cuối và mốc từng chữ theo timeline bài gốc. Trình phát dùng just_audio, hiển thị lời theo vị trí phát, hỗ trợ tua và chuyển giữa nhạc nền với giọng hát. Kết quả được lưu theo SHA-256 của file gốc (hoặc ID video YouTube) để dùng lại.

Có thể tạo karaoke từ video YouTube: bấm **Chia sẻ → Karaoke Anything** trong app YouTube, hoặc dán link qua nút **Nhập link YouTube**. App hiện tên và thời lượng video để xác nhận, tải luồng audio gốc (bỏ qua bản lồng tiếng) bằng NewPipeExtractor ngay trên máy, rồi chạy tiếp luồng tách giọng và nhận lời như với file trên máy. Kết quả được lưu theo ID video nên mở lại cùng link không phải tải lại.

Video có chữ "karaoke" trong tiêu đề đã có sẵn lời trên hình, nên được phát thẳng bằng trình phát nhúng chính thức của YouTube (`lib/youtube_video_screen.dart`), không tải về hay tách lời. Xoay ngang thì video phủ kín màn hình. Nhận dạng chỉ dựa vào tiêu đề, nên luôn có nút đổi: "Không phải karaoke? Tách lời" trên màn hình video, và nút phát video gốc trên màn hình hát. Bài đã từng tách lời thì mở bản đã tạo. Video mà chủ kênh tắt nhúng sẽ báo lỗi trong trình phát; khi đó dùng nút tách lời.

Tính năng YouTube chỉ dành cho dùng cá nhân: nó vi phạm Điều khoản YouTube nên không thể phát hành trên Google Play, và NewPipeExtractor dùng license GPLv3. Khi YouTube thay đổi và tải không được nữa, cập nhật phiên bản `NewPipeExtractor` trong `android/app/build.gradle.kts` theo bản NewPipe đang dùng.

Nút **Lời bài hát** trên màn hình karaoke cho phép dán lời đúng, hoặc lấy lời từ mô tả video YouTube. App căn từng âm tiết của lời đúng với kết quả nhận dạng (`lib/lyrics_align.dart`), nên chữ hiển thị luôn đúng và thời gian lấy từ những chữ nhận đúng. Lời nhận dạng gốc được giữ lại để quay về. Whisper nhận dạng trên bản nhạc gốc, còn khoảng lặng để cắt câu được tìm trên giọng đã tách. Cấu hình này được chọn theo bộ đo trong `tools/eval` (10 bài, lời chuẩn từ LRCLIB): khi dán lời, 52% câu bắt đầu lệch dưới 1 giây và 74% lệch dưới 2 giây.

Xử lý xong một bài, app tự tìm lời trên LRCLIB theo tên bài (bài trong máy thì kèm tên ca sĩ). App căn từng kết quả với lời nhận dạng và chọn kết quả phủ nhiều nhất. Nếu lời phủ từ 30% trở lên, app thay vào: dùng mốc thời gian có sẵn khi đã kiểm tra khớp với bài, không thì tự căn. Trên màn hình hát, một dòng nhỏ cho biết lời đang lấy từ đâu, kèm nút **Đổi** để chọn bản khác và **Bỏ** để quay về lời nhận dạng. App chỉ tìm một lần cho mỗi bài và không ghi đè lời người dùng đã dán hoặc đã chọn. Trong `tools/eval`, cách này chọn đúng 16/16 bài, và tỷ lệ câu hiện đúng chữ, lệch ≤1 giây tăng từ 3% lên 82%.

Câu đang hát được tô màu dần theo từng âm tiết (`lib/karaoke_line.dart`), giống màn hình karaoke ngoài quán. Mốc mỗi âm tiết lấy từ phép căn lời, nên luôn có sẵn dù lời đến từ nhận dạng, LRCLIB hay do người dùng dán. Bài xử lý bằng bản cũ chưa có mốc chữ thì các âm tiết được rải đều trong câu. Danh sách **Đổi** lời xếp kết quả theo mức khớp với giọng hát và hiện "khớp X%"; chọn một bản khớp dưới 30% thì app hỏi lại.

Hỗ trợ bài tiếng Anh. Nếu model tiếng Việt nhận dạng không tự tin, app tải Zipformer-en (khoảng 70 MB, chỉ tải lần đầu gặp bài tiếng Anh), nhận dạng lại và giữ kết quả tự tin hơn. Ngôn ngữ được ghi trong `meta.json`. Tìm và căn lời, mốc từng chữ và chạy chữ đều hoạt động với tiếng Anh. Chưa hỗ trợ tiếng Hàn, Nhật, Trung: các tiếng này cần model riêng và cách tách chữ theo ký tự.

Nhận dạng lời dùng Zipformer-vi 30M (huấn luyện trên 6.000 giờ tiếng Việt), có mốc thời gian cho từng chữ. Trong `tools/eval`, model này sai 35% âm tiết trên bài gốc và 41% trên remix, so với 70% và 76% của Whisper base. Model dùng license CC BY-NC-ND 4.0, chỉ dùng cá nhân, phi thương mại. Khi chọn lời từ LRCLIB mà có mốc thời gian dài bằng bài, app kiểm tra mốc đó với giọng hát rồi dùng luôn (remix: 6/6 bài, 100% câu lệch dưới 1 giây). Đã thử UVR MDX-Net để làm beat sạch hơn: chỉ hơn Spleeter 0,6 dB, chậm hơn 37 lần, cần vài GB RAM, nên chưa đưa vào app.

Mục tiêu chính là bản remix và bản phối lại, những bài thường không có karaoke. Nút **Tìm lời trên mạng** bỏ các chữ chỉ phiên bản ("Remix", tên người remix, "Speed up"…) khỏi tiêu đề, rồi tra lời bài gốc trên LRCLIB. Thuật toán căn lời cho phép một câu hiện nhiều lần khi điệp khúc lặp lại, kể cả khi lời chỉ ghi điệp khúc một lần. Bộ đo `tools/eval` có thêm 11 bản remix. Với remix, nút thắt hiện nay là chất lượng tách giọng và nhận dạng (Whisper sai 82% âm tiết), nên bước tiếp theo là UVR MDX-Net.

Kết quả đo các model khác (UVR MDX-Net, Whisper base và small, VietLyrics) nằm trong `tools/eval/README.md`. Phần thiết kế bên dưới là kế hoạch ban đầu, giữ lại để tham khảo.

Màn hình hát hiện ảnh bìa của bài phía trên dòng lời (thumbnail YouTube 16:9, hoặc ảnh nhúng trong file nhạc, vuông), và dùng chính ảnh đó làm nền mờ, phủ tối. Màn hình thấp thì bỏ ảnh để đủ chỗ cho hai dòng lời. Ảnh được lưu vào thư mục của bài dưới dạng WebP rộng 640 px (`artwork.webp`, vài chục KB), nên vẫn hiện khi offline. Với YouTube, app lấy thumbnail lớn nhất có được và cắt bỏ viền đen. Bài YouTube đã tạo cũng mở được khi offline, không cần đọc lại thông tin video.

Icon app và màn hình khởi động dùng logo trong `tools/branding/` (logo trắng trên nền gradient cam). Chạy `tools/branding/make_icons.py` (cần Pillow) để tạo lại icon và ảnh splash cho mọi mật độ màn hình. Android 12 trở lên tự vẽ splash từ icon trên nền cam, máy cũ dùng `launch_background.xml`.

Giao diện dùng phong cách glass: nền tối với quầng cam tĩnh; thẻ bo tròn có nền trong mờ và viền mỏng; màu chủ đạo cam (`lib/ui/theme.dart`, `lib/ui/glass.dart`). Để máy yếu chạy mượt, blur (`BackdropFilter`) chỉ dùng cho bottom sheet, là thứ nổi trên nội dung và chỉ hiện ra khi cần. Thẻ trong danh sách và bảng điều khiển phát nhạc dùng nền trong mờ, không blur, vì nằm trên nền tĩnh nên nhìn như nhau mà không tốn GPU mỗi khung hình. Câu đang hát chỉ vẽ lại khi vị trí phát thay đổi.

## 1. Thư viện audio trên máy

Bản Flutter hiện tại hỗ trợ Android. App xin quyền đọc audio và lấy danh sách file mà Android đã lập chỉ mục qua MediaStore. Người dùng có thể quét lại, tìm theo tên bài hoặc nghệ sĩ, chọn bài và nghe thử bản gốc. Màn hình chuẩn bị karaoke nhận URI của bài đã chọn để dùng làm đầu vào cho bước xử lý.

Có thể thử bằng cách chép vài bài vào thư mục Music trên thiết bị, mở app, cấp quyền đọc audio, chọn bài và bấm **Nghe thử bản gốc**.

## 2. Tách giọng hát và nhạc nền trên thiết bị

Tích hợp model chạy local và tải model khi người dùng sử dụng lần đầu. Đọc audio từ URI đã chọn, hiển thị tiến độ xử lý và lưu hai track đầu ra. Mốc hoàn thành là người dùng chọn một bài có sẵn trên máy và nghe được track nhạc nền đã tách.

## 3. Nhận diện lời và phát karaoke

Dùng track giọng hát đã tách làm đầu vào cho model nhận diện lời. Tạo timestamp cho từng câu và đồng bộ lời với track nhạc nền, kể cả khi người dùng tua bài. Kiểm tra độ chính xác với các bài tiếng Việt trước khi mở rộng bộ bài kiểm thử.

## 4. Nhập từ link chia sẻ YouTube

Thêm luồng dán link chia sẻ YouTube, tiếp nhận audio từ video được phép tải về và chuyển file thu được vào cùng luồng tách giọng, nhận diện lời và phát karaoke. Mốc hoàn thành là người dùng đi từ link chia sẻ đến màn hình hát trong app.

## 5. Hát ngay khi đang xử lý

Người dùng không phải chờ xử lý xong cả bài. Sau khối 20 giây đầu tiên, màn hình hát hiện ra và có thể bấm phát, trong khi phần sau của bài vẫn được xử lý ở nền. Trên emulator, bài 3 phút hát được sau 2,4 giây thay vì 16 giây. Tổng thời gian xử lý không chậm hơn: 15,9 giây so với 16,4 giây của bản trước, trung bình 3 lần đo xen kẽ.

Cách làm (`lib/live_song.dart`):
- Nhạc nền được phát thẳng từ `music.pcm` trong lúc Spleeter ghi file này. `StreamAudioSource` của just_audio phục vụ file dưới dạng WAV, với độ dài cuối cùng biết trước từ bản PCM gốc. Khi người hát bắt kịp phần đang xử lý, player tự chờ (nút phát hiện vòng xoay).
- File được mở một lần, nên vẫn đọc được sau khi xử lý xong và file tạm bị xóa. Nhờ vậy nhạc phát liền mạch, không phải đổi nguồn. Chỉ khi chuyển Beat/Giọng thì player mới đổi sang các file AAC đã lưu.
- Lời hiện dần theo từng câu. Bước nhận lời đọc giọng đã tách ngay trong lúc file đang được ghi, và dò khoảng lặng trực tiếp trên bản 44,1 kHz.
- Chỉ cho tua tới phần đã xử lý (trừ lề 3 giây). Thanh tua hiện phần đã xong bằng màu nhạt hơn.
- Trên máy chậm (xử lý chậm hơn tốc độ phát), app chờ đến khi phát từ đầu tới cuối mà không bắt kịp phần đang xử lý, dựa trên tốc độ đo được từ đầu bài.
- Trong lúc xử lý, nút Beat/Giọng và Lời bị tắt. Nhận lại bằng model tiếng Anh và bước chọn lời cuối cùng vẫn chạy sau khi có lời của cả bài, rồi thay lời đang hiện.
- App tìm lời trên LRCLIB ngay khi bắt đầu xử lý. Mỗi khi nhận thêm câu, app căn các kết quả với phần đã nghe (`chooseEarlyLyrics`); khi một bản lời khớp rõ, câu đã nghe hiện bằng chữ của lời đó thay cho lời nhận dạng thô. Vì vài câu đầu dễ khớp nhầm, ngưỡng cao hơn lúc có cả bài: từ 40 âm tiết và khớp ≥60%, hoặc từ 100 âm tiết và khớp ≥45%. Trong `tools/eval/partial_lyrics.dart` (25 bài cắt ở 20–90 giây), lời bài khác khớp tối đa 47% từ 40 âm tiết và 28% từ 100 âm tiết. Kết quả tìm được dùng lại cho bước chọn lời cuối cùng. Trong lúc chờ tìm và căn, màn hình hiện "Đang nhận diện lời…" chứ không hiện lời nhận dạng thô (dễ sai), để không có câu sai chạy một lúc rồi mới đổi; lời thô chỉ hiện khi chắc không có lời chuẩn: không tìm thấy, mất mạng hay LRCLIB quá 10 giây, hoặc đã nghe 100 âm tiết mà không bản nào khớp. Đã khớp rồi thì các lần sau chỉ căn lại bản đó.
- Cache chỉ được ghi khi cả bài đã xong. Thoát giữa chừng thì xử lý bị hủy và thư mục tạm bị dọn như trước.

Còn lại cần đo trên điện thoại thật: thời gian tới lúc hát được, và việc chạy song song tách giọng với nhận lời có làm máy nóng hoặc chậm hơn không.

## 6. Hàng đợi hát lần lượt

Hát lần lượt nhiều bài như ở quán karaoke (`lib/song_queue.dart`, `lib/queue_screen.dart`):
- Nút "thêm vào hàng đợi" ở thư viện nhạc, kết quả tìm YouTube, màn hình link YouTube và màn hình bài hát. Có hai lựa chọn: thêm vào cuối, hoặc "Hát tiếp theo" để chen lên đầu. Hàng đợi chứa được cả bài cần tách lời lẫn video karaoke.
- Màn hình hàng đợi: kéo để đổi thứ tự, vuốt để xóa, xóa hết, và nút "Bắt đầu hát". Màn hình chính có thanh "Hàng đợi · N bài". Hàng đợi được lưu vào `queue.json` nên còn sau khi tắt app.
- Chuẩn bị trước: khi không có bài nào đang xử lý, app tách lời bài karaoke đầu tiên chưa sẵn sàng trong hàng đợi. Tới lượt thì màn hình hát nhận lại đúng công việc đó (`SongJob`), kể cả khi nó đang chạy dở, nên không phải xử lý lại. Mở một bài khác ngoài hàng đợi thì việc chuẩn bị trước bị dừng, để bài đó không phải chờ. Có công tắc tắt cho máy yếu.
- Tên người hát (không bắt buộc): bảng thêm bài có các chip tên gần đây và nút ghi tên mới; không chọn thì bài vẫn được thêm ngay. Chạm vào một bài trong hàng đợi để ghi, đổi hoặc bỏ tên. Thẻ chuyển bài hiện "Mời <tên> lên hát".
- Hết bài: thẻ "Bài tiếp theo" đếm ngược 5 giây, có nút "Hát luôn" và "Ở lại". Bài mở từ hàng đợi tự phát. Màn hình hát và màn hình video có nút ⏭ qua bài. Video YouTube dùng IFrame API để biết khi nào hết video; video bị chặn nhúng thì tự chuyển sang bài sau.

## 7. Hát tiếp khi rời màn hình hát

Bài đang hát sống trong `NowPlaying` (`lib/now_playing.dart`), không gắn với màn hình hát: bấm Back để đi chọn thêm bài thì nhạc vẫn phát và bài đang xử lý vẫn xử lý tiếp. Mở lại cùng bài (từ thanh đang phát, hàng đợi hay thư viện) thì tiếp tục đúng chỗ. Mở bài khác hoặc video karaoke thì bài cũ dừng, như ở quán.

Thanh đang phát (`lib/now_playing_bar.dart`) nằm cuối mọi màn hình trừ màn hình hát và video: ảnh bìa, tên bài, thời gian hoặc trạng thái xử lý, vạch tiến độ, nút phát/dừng và nút tắt bài; chạm vào để quay lại màn hình hát. Hết bài khi đang ở màn hình khác, thanh đếm ngược "Bài tiếp theo sau N giây" rồi tự hát bài kế; nếu bài kế là video thì thanh mời chạm để phát.

Khi app chạy nền, bài đang hát hiện trong thông báo phát nhạc của Android, trên màn hình khóa và nhận nút tai nghe (`lib/media_controls.dart`, thư viện `audio_service`): ảnh bìa, tên bài, người hát hoặc trạng thái xử lý, thanh tua, nút phát/dừng, qua bài (khi hàng đợi còn bài) và tắt. Dịch vụ nền loại phát nhạc giữ app chạy khi tắt màn hình. Lúc đang tách lời mà chưa hát, thông báo "Đang tạo karaoke" giữ app chạy; khi bắt đầu hát thì nó nhường cho thông báo phát nhạc, nên chỉ có một thông báo. Vuốt tắt app thì bài dừng. Video karaoke YouTube không phát nền được (trình phát nhúng của YouTube dừng khi app chạy nền).

## 8. Xoay ngang và máy tính bảng

- Màn hình hát xoay ngang (hoặc trên màn hình rộng) chia đôi: ảnh bìa, nguồn lời và điều khiển bên trái; lời hát bên phải, cỡ chữ theo chiều cao màn hình (22–48).
- Thư viện và kết quả tìm YouTube xếp thành lưới nhiều cột khi đủ chỗ (`SongList` trong `lib/ui/glass.dart`); điện thoại xoay ngang có 2 cột.
- Ô tìm YouTube nhớ 15 lần tìm gần nhất (`lib/search_history.dart`, file `youtube_searches.json` trên máy). Ô trống thì hiện "Tìm gần đây": chạm để tìm lại, ✕ để bỏ một mục, **Xóa hết** để xóa lịch sử. App tự tìm khi người dùng ngừng gõ 1 giây, nên lần tìm kéo dài hoặc rút ngắn lần ngay trước ("tinh ta" rồi "tinh ta hai nga") thay luôn mục đó, không để lại mục gõ dở.
- Màn hình thấp (điện thoại xoay ngang): ô tìm trong thư viện nằm cạnh tiêu đề, ba nút thu thành một dòng; màn hình "Chuẩn bị karaoke" chia hai cột.
- Các màn hình khác giới hạn bề ngang nội dung (760 điểm, lưới 1.200 điểm) và đặt giữa, để không bị kéo dãn trên máy tính bảng.

## 9. Chỉnh tone và báo bản mới

- Chỉnh tone trên màn hình hát: nút −/+ giữa hai mốc thời gian, mỗi bước nửa cung, từ −6 tới +6, giữ nguyên tốc độ (`setPitch` của just_audio). Chạm vào chữ "Tone" để về tone gốc. Tone được nhớ theo bài (`tone.txt` trong thư mục của bài); chọn lúc đang xử lý thì lưu khi xử lý xong.
- Chỉnh lệch lời: nút Lời trên màn hình hát mở bảng "Lời bị lệch?" với nút "Hiện sớm hơn" và "Hiện muộn hơn", mỗi lần 0,25 giây (tối đa ±10 giây), và lối vào sửa/dán lời. Độ lệch được nhớ theo bài (`lyrics_offset.txt`).
- Báo bản mới: màn hình chính hỏi GitHub bản phát hành mới nhất, tối đa 3 giờ một lần, khi mở app và khi quay lại app từ nền (`lib/update_check.dart`). Có bản mới hơn thì hiện thẻ "Có bản mới", nút Tải mở APK mới nhất, nút ✕ để bỏ qua bản đó. Màn Giới thiệu có nút "Kiểm tra bản mới" để hỏi ngay. Bấm **Cập nhật** thì app tự tải APK (`lib/app_updater.dart`), kiểm tra SHA-256 mà GitHub ghi cho file, rồi mở trình cài đặt của Android; người dùng chỉ cần bấm Cài đặt. Lần đầu Android bắt bật "Cho phép từ nguồn này" cho Karany; quay lại app thì trình cài đặt tự mở. Android chỉ cho cài đè khi APK ký cùng khoá, nên không cài nhầm được bản giả. Tải lỗi thì có nút tải bằng trình duyệt.
- Tìm lời: tiêu đề kiểu "TRỐNG CƠM, Dân ca quan họ…" hay "Karaoke: Trống Cơm" giờ thử thêm từng đoạn giữa dấu phẩy, hai chấm, chấm phẩy.

## 10. Hát cùng ca sĩ (song ca)

Model tách giọng chỉ chia giọng và nhạc nền, không tách được từng ca sĩ. Nhưng song ca thường hát luân phiên từng câu, nên app tắt giọng gốc theo thời gian (`lib/duet.dart`):
- Đoán giọng từng câu theo cao độ (YIN trên giọng đã tách, 8 kHz), chia hai nhóm trầm/cao; chênh dưới 0,4 quãng tám thì coi là không phải song ca nam–nữ. Câu không đo được cao độ lấy giọng câu trước.
- Nút Beat trên màn hình hát mở bảng chọn: Nhạc nền, Giọng đã tách, Song ca giọng nam, Song ca giọng nữ, Gán giọng từng câu.
- Song ca: FFmpeg trộn nhạc nền với giọng gốc, tắt giọng gốc ở câu của người hát và câu "Cả hai" (rộng thêm 0,2 giây trước, 0,3 giây sau). Bản trộn lưu trong thư mục bài, chỉ trộn lại khi đổi giọng. Lời câu của ca sĩ chạy màu xanh, câu của người hát màu cam.
- Màn hình "Giọng từng câu" để sửa đoán sai; sửa một câu thì các câu liền sau cùng giọng đổi theo. Lưu trong `duet_voices.json`.
- Giới hạn: câu hai người hát chồng lên nhau chỉ tắt hết hoặc giữ hết; song ca cùng giới phải gán tay.

## 11. Bỏ qua dạo đầu và nhạc dạo

Khi không có câu nào đang hát và còn ít nhất 6 giây tới câu kế trong một khoảng nghỉ dài từ 10 giây, màn hình hát hiện nút "Bỏ qua dạo đầu" (trước câu đầu) hoặc "Bỏ qua nhạc dạo" (giữa bài, như các đoạn drop của remix). Bấm vào nhảy tới 3 giây trước câu kế, chỗ chấm đếm ngược hiện ra; có tính độ lệch lời và không vượt quá phần đã xử lý (`skipTarget` trong `lib/karaoke_line.dart`).

## 12. Tải video karaoke để chỉnh tone và hát offline

Video karaoke phát bằng trình phát nhúng của YouTube không đổi được tone, không hát nền, không offline. Trên màn hình video có nút − Tone + và nút "Tải về: chỉnh tone, hát offline"; bấm vào hiện popup giải thích rồi tải:
- Luồng hình không tiếng ≤480p (H.264/MP4 nếu có) và luồng tiếng, cùng cơ chế tải theo đoạn; không tách giọng, không nhận lời vì video đã là karaoke (`prepareKaraokeVideo`). Lưu trong `karaoke-v3-ytv-<id>` (khoảng 5 MB/phút).
- Khi hát, video phát từ file trên máy, tắt tiếng và không giành quyền âm thanh (`mixWithOthers`); tiếng phát qua just_audio nên đổi tone được. Video đi theo tiếng, nhảy lại khi lệch quá 250 ms (`lib/synced_video.dart`).
- Dùng chung phiên hát với bài thường: thanh đang phát, thông báo phát nhạc, hàng đợi, nhớ tone theo bài. Chạy nền thì tiếng chạy tiếp, mở lại video tự nhảy đúng chỗ.
- Mở lại video đã tải (từ tìm kiếm, link, hàng đợi) thì tự dùng bản trên máy. Bài YouTube trong màn hình Bộ nhớ chạm vào là mở, nên offline vẫn tới được.

## Thiết kế kỹ thuật đề xuất

Các model dưới đây là ứng viên cho prototype Android ARM64. Kết quả đo trên thiết bị thật sẽ quyết định checkpoint và cấu hình dùng cho MVP.

| Hạng mục | Lựa chọn cho prototype |
| --- | --- |
| Giao diện và xử lý | Flutter hiển thị thư viện, tiến độ và lời karaoke. Kotlin đọc audio và chạy tác vụ nền. Flutter gửi URI qua platform channel và nhận tiến độ theo từng bước. |
| Nguồn audio | Giữ MediaStore cho thư viện hiện tại. Thêm nút **Chọn file** bằng Storage Access Framework cho audio ngoài thư viện. Cả hai dùng chung đầu vào `content://`. |
| Giải mã và tách nhạc | Dùng MediaExtractor và MediaCodec để giải mã PCM. Thử MDX-Net ONNX với ONNX Runtime Android, bắt đầu từ checkpoint UVR-MDX-NET Inst HQ 3. Xử lý theo khối chồng lấn đúng cấu hình model. So sánh chất lượng với Demucs `htdemucs` trên máy dev và xác minh license của từng checkpoint trước khi phân phối. |
| Nhận diện lời | Thử Whisper Small đa ngôn ngữ, lượng tử hóa Q5, chạy bằng whisper.cpp. Đưa vocal về mono 16 kHz, dùng ngôn ngữ `vi` cho bài tiếng Việt và lấy timestamp theo đoạn. Đối chiếu với Large v3 Turbo trên máy dev. |
| Phát karaoke | Dùng Jetpack Media3 ExoPlayer để phát nhạc nền stereo và lấy vị trí phát. Lưu lời theo câu với mốc đầu và cuối tính bằng mili giây trong JSON. Cập nhật câu đang hát theo vị trí phát, kể cả sau khi tua. Thêm thao tác sửa lời và thời điểm xuất hiện. |

Giữ chung timeline giữa audio gốc, vocal và nhạc nền. Nếu bỏ qua đoạn im lặng trước khi nhận diện, quy đổi timestamp về vị trí trong bài gốc trước khi lưu.

Tải weights khi cần, kiểm tra checksum rồi cho xử lý offline. Cho phép hủy tác vụ và lưu kết quả theo bài cùng phiên bản model để tái sử dụng. Đo hiệu năng CPU trước khi chọn phương án tăng tốc.

### Benchmark trước khi chốt model

1. Thử khoảng 10 bài tiếng Việt gồm ballad, rap, song ca và bài nhiều bè. Trên một điện thoại Android ARM64, chọn bài từ thư viện, chạy tách và phát được nhạc nền.
2. Nghe lượng giọng còn sót, nhạc cụ bị mất và lỗi ở điểm nối. Ghi thời gian xử lý, RAM đỉnh và nhiệt trên thiết bị.
3. Chạy cùng cấu hình Whisper trên bản gốc và vocal đã tách. So sánh lỗi ký tự có tính dấu và độ lệch timestamp theo câu với lời và thời điểm đã kiểm tra thủ công.
4. Giữ nhập từ YouTube ở lớp nguồn audio. Xác minh kênh phân phối và chính sách YouTube trước khi triển khai tải hoặc tách audio từ link chia sẻ.

### Tài liệu tham chiếu

- [Android Storage Access Framework](https://developer.android.com/training/data-storage/shared/documents-files)
- [ONNX Runtime Mobile](https://onnxruntime.ai/docs/tutorials/mobile/) · [Audio Separator](https://github.com/nomadkaraoke/python-audio-separator) · [Demucs](https://github.com/facebookresearch/demucs)
- [Whisper](https://github.com/openai/whisper) · [whisper.cpp](https://github.com/ggml-org/whisper.cpp)
- [Media3 ExoPlayer](https://developer.android.com/media/media3/exoplayer)
- [Chính sách YouTube API](https://developers.google.com/youtube/terms/developer-policies-guide)
