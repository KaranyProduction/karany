import 'dart:io';

import 'package:material_ui/material_ui.dart';

import 'lyrics_search.dart';
import 'lyrics_search_sheet.dart';
import 'lyrics_store.dart';
import 'ui/glass.dart';
import 'ui/theme.dart';
import 'youtube.dart';

/// Below this share of matched syllables, the lyrics probably belong to
/// another song. Correct lyrics scored 15% to 78% in tools/eval.
const _suspicious = 0.1;

/// Lets the user paste the real lyrics; the app then times them to the song.
/// Pops with a message for the player when the shown lyrics changed.
class LyricsScreen extends StatefulWidget {
  const LyricsScreen({
    super.key,
    required this.song,
    required this.source,
    required this.title,
    required this.length,
  });

  final Directory song;
  final String source;
  final String title;

  /// Length of the recording, to recognize synced lyrics made for it.
  final Duration? length;

  @override
  State<LyricsScreen> createState() => _LyricsScreenState();
}

class _LyricsScreenState extends State<LyricsScreen> {
  final _text = TextEditingController();

  /// The online entry the text came from, while the text is unchanged.
  LyricsMatch? _picked;
  bool _pasted = false;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    _text.addListener(_onEdit);
    pastedLyrics(widget.song).then((text) {
      if (!mounted || text == null) return;
      setState(() {
        _pasted = true;
        _text.text = text;
      });
    });
  }

  void _onEdit() {
    if (_picked != null && _text.text != _picked!.lyrics) _picked = null;
  }

  @override
  void dispose() {
    _text.removeListener(_onEdit);
    _text.dispose();
    super.dispose();
  }

  void _say(String message) =>
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(message)));

  Future<void> _fromDescription() async {
    setState(() => _busy = true);
    try {
      final video = await youtubeInfo(widget.source);
      final lyrics = lyricsFromDescription(video.description);
      if (!mounted) return;
      if (lyrics == null) {
        _say('Mô tả video không có lời bài hát.');
      } else {
        _text.text = lyrics;
        _say('Đã lấy lời từ mô tả. Hãy kiểm tra và sửa nếu cần.');
      }
    } on StateError catch (error) {
      if (mounted) _say(error.message);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _searchOnline() async {
    final recognized = await recognizedLyrics(widget.song);
    if (!mounted) return;
    final picked = await pickLyricsOnline(
      context,
      widget.title,
      widget.length,
      recognized: recognized,
    );
    if (picked == null || !mounted) return;
    final match = picked.$1;
    _text.text = match.lyrics;
    _picked = match;
    _say('Đã điền lời. Bấm "Căn lời theo bài hát" để áp dụng.');
  }

  Future<void> _apply() async {
    final text = _text.text.trim();
    if (text.isEmpty) return;
    setState(() => _busy = true);
    try {
      final picked = _picked;
      var note = '';
      if (picked != null && picked.fits(widget.length)) {
        final fitted = await fitSynced(widget.song, picked.synced);
        if (!mounted) return;
        if (fitted != null) {
          await savePasted(
            widget.song,
            text,
            fitted.lines,
            source: LyricsSource(
              LyricsKind.onlineSynced,
              track: picked.track,
              artist: picked.artist,
            ),
          );
          final shift = fitted.offset == 0
              ? ''
              : ', dời ${(fitted.offset / 1000).toStringAsFixed(1)} giây';
          if (mounted) {
            Navigator.pop(
              context,
              'Đã dùng mốc thời gian có sẵn của LRCLIB, đã kiểm tra khớp '
              'với bài$shift.',
            );
          }
          return;
        }
        note =
            ' Mốc thời gian có sẵn không khớp bản này nên đã căn theo '
            'giọng hát.';
      }
      final aligned = await alignPasted(widget.song, text);
      if (!mounted) return;
      if (aligned.lines.isEmpty) {
        _say('Không tìm thấy câu hát nào trong lời đã dán.');
        return;
      }
      final percent = (aligned.matched * 100).round();
      if (aligned.matched < _suspicious) {
        final keep = await showDialog<bool>(
          context: context,
          builder: (context) => AlertDialog(
            content: Text(
              'Lời này chỉ khớp $percent% với giọng hát trong bài, có thể '
              'là lời của bài khác hoặc phiên bản khác. Thời gian hiển thị '
              'sẽ không chính xác. Vẫn dùng?',
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(context, false),
                child: const Text('Sửa lại'),
              ),
              FilledButton(
                onPressed: () => Navigator.pop(context, true),
                child: const Text('Vẫn dùng'),
              ),
            ],
          ),
        );
        if (keep != true || !mounted) return;
      }
      await savePasted(
        widget.song,
        text,
        aligned.lines,
        source: picked == null
            ? const LyricsSource(LyricsKind.pasted)
            : LyricsSource(
                LyricsKind.online,
                track: picked.track,
                artist: picked.artist,
              ),
      );
      if (mounted) {
        Navigator.pop(
          context,
          'Đã căn ${aligned.lines.length} câu theo bài hát '
          '(khớp $percent% âm tiết).$note',
        );
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _restore() async {
    setState(() => _busy = true);
    await restoreRecognized(widget.song);
    if (mounted) Navigator.pop(context, 'Đã quay lại lời nhận dạng tự động.');
  }

  @override
  Widget build(BuildContext context) {
    return GlassScaffold(
      title: const Text('Lời bài hát'),
      actions: [
        if (_pasted)
          IconButton(
            tooltip: 'Dùng lại lời nhận dạng tự động',
            icon: const Icon(Icons.restore_rounded),
            onPressed: _busy ? null : _restore,
          ),
      ],
      body: Padding(
        padding: const EdgeInsets.fromLTRB(16, 64, 16, 16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              'Dán lời đúng của bài, mỗi câu một dòng. App sẽ tự căn thời '
              'gian từng câu theo giọng hát. Nên dán đủ cả các đoạn điệp '
              'khúc lặp lại.',
              style: Theme.of(context).textTheme.bodyMedium
                  ?.copyWith(color: AppColors.muted),
            ),
            const SizedBox(height: 12),
            Expanded(
              child: TextField(
                onTapOutside: hideKeyboard,
                controller: _text,
                expands: true,
                maxLines: null,
                textAlignVertical: TextAlignVertical.top,
                keyboardType: TextInputType.multiline,
                decoration: const InputDecoration(hintText: 'Lời bài hát…'),
              ),
            ),
            const SizedBox(height: 12),
            Row(
              children: [
                Expanded(
                  child: OutlinedButton.icon(
                    onPressed: _busy ? null : _searchOnline,
                    icon: const Icon(Icons.travel_explore_rounded),
                    label: const Text('Tìm lời trên mạng'),
                  ),
                ),
                if (isYoutubeLink(widget.source)) ...[
                  const SizedBox(width: 8),
                  Tooltip(
                    message: 'Lấy từ mô tả video YouTube',
                    child: IconButton.outlined(
                      onPressed: _busy ? null : _fromDescription,
                      style: IconButton.styleFrom(
                        side: const BorderSide(color: AppColors.edge),
                        backgroundColor: AppColors.glass,
                        fixedSize: const Size.square(52),
                      ),
                      icon: const Icon(Icons.description_rounded),
                    ),
                  ),
                ],
              ],
            ),
            const SizedBox(height: 10),
            FilledButton.icon(
              onPressed: _busy ? null : _apply,
              icon: _busy
                  ? const SizedBox.square(
                      dimension: 18,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : const Icon(Icons.sync_rounded),
              label: const Text('Căn lời theo bài hát'),
            ),
          ],
        ),
      ),
    );
  }
}
