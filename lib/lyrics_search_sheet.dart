import 'dart:isolate';

import 'package:material_ui/material_ui.dart';

import 'lyrics_align.dart';
import 'lyrics_search.dart';
import 'ui/glass.dart';
import 'ui/theme.dart';
import 'youtube_screen.dart' show formatDuration;

/// An entry the user picked, with how well it fits the song if that was
/// measured.
typedef PickedLyrics = (LyricsMatch, LyricsFit?);

/// Searches LRCLIB for the song behind [title] and returns the entry the
/// user picks, or null. With [recognized] lyrics, results are ranked by how
/// well they fit the song, as automatic lookup does; [length] marks synced
/// lyrics made for a recording of this length.
Future<PickedLyrics?> pickLyricsOnline(
  BuildContext context,
  String title,
  Duration? length, {
  List<TimedText>? recognized,
}) => showGlassSheet<PickedLyrics>(
  context: context,
  builder: (_) =>
      _LyricsSearch(title: title, length: length, recognized: recognized),
);

/// How well each of [matches] fits [heard], off the UI thread. Top-level so
/// the closure sent to the isolate holds only these two lists, not the
/// state of the async method that calls it.
Future<List<LyricsFit>> _scoreAll(
  List<TimedText> heard,
  List<LyricsMatch> matches,
) => Isolate.run(
  () => [
    for (final m in matches)
      LyricsFit.of(alignLyrics(heard, lyricLines(m.lyrics))),
  ],
);

class _LyricsSearch extends StatefulWidget {
  const _LyricsSearch({
    required this.title,
    required this.length,
    required this.recognized,
  });

  final String title;
  final Duration? length;
  final List<TimedText>? recognized;

  @override
  State<_LyricsSearch> createState() => _LyricsSearchState();
}

class _LyricsSearchState extends State<_LyricsSearch> {
  late final _query = TextEditingController(
    text: lyricsQueries(widget.title).firstOrNull ?? '',
  );
  List<PickedLyrics>? _results;
  String? _error;

  @override
  void initState() {
    super.initState();
    // The first search pools every form of the title, as automatic lookup.
    _run(() => searchAllLyrics(widget.title));
  }

  @override
  void dispose() {
    _query.dispose();
    super.dispose();
  }

  Future<void> _run(Future<List<LyricsMatch>> Function() search) async {
    setState(() {
      _results = null;
      _error = null;
    });
    try {
      final matches = await search();
      final heard = widget.recognized;
      final List<PickedLyrics> results;
      if (heard == null || heard.isEmpty) {
        // Without recognition, synced lyrics of the same length first.
        results = [
          for (final m in matches)
            if (m.fits(widget.length)) (m, null),
          for (final m in matches)
            if (!m.fits(widget.length)) (m, null),
        ];
      } else {
        final scores = await _scoreAll(heard, matches);
        results = rankLyrics([
          for (var i = 0; i < matches.length; i++) (matches[i], scores[i]),
        ], widget.length);
      }
      if (mounted) setState(() => _results = results);
    } on StateError catch (error) {
      if (mounted) setState(() => _error = error.message);
    } on Object {
      if (mounted) setState(() => _error = 'Không tìm được lời. Thử lại sau.');
    }
  }

  void _search() {
    final query = _query.text.trim();
    if (query.isNotEmpty) _run(() => searchLyrics(query));
  }

  String _describe(PickedLyrics result) {
    final (match, fit) = result;
    final fits = fit == null || fit.good;
    return [
      match.artist,
      formatDuration(match.duration),
      if (fit != null) 'khớp ${(fit.heard * 100).round()}%',
      if (match.isRemix) 'remix',
      if (fits && match.fits(widget.length)) 'có giờ khớp bài',
    ].join(' · ');
  }

  @override
  Widget build(BuildContext context) {
    final results = _results;
    return Padding(
      padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(context).bottom),
      child: SizedBox(
        height: MediaQuery.sizeOf(context).height * 0.75,
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
              child: TextField(
                onTapOutside: hideKeyboard,
                controller: _query,
                textInputAction: TextInputAction.search,
                onSubmitted: (_) => _search(),
                decoration: InputDecoration(
                  labelText: 'Tên bài hát, ca sĩ',
                  suffixIcon: IconButton(
                    tooltip: 'Tìm',
                    icon: const Icon(Icons.search),
                    onPressed: _search,
                  ),
                ),
              ),
            ),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16),
              child: Text(
                widget.recognized == null
                    ? 'Remix dùng lời bài gốc, nên có thể chọn bài gốc. Lời '
                          'lấy từ LRCLIB, chỉ gửi đi tên bài.'
                    : '"Khớp" là phần giọng hát trong bài mà lời này giải '
                          'thích được: lời đúng bài thường từ 40% trở lên. '
                          'Lời lấy từ LRCLIB, chỉ gửi đi tên bài.',
                style: Theme.of(context).textTheme.bodySmall
                    ?.copyWith(color: AppColors.muted),
              ),
            ),
            const SizedBox(height: 8),
            Expanded(
              child: _error != null
                  ? Center(child: Text(_error!, textAlign: TextAlign.center))
                  : results == null
                  ? const Center(child: CircularProgressIndicator())
                  : results.isEmpty
                  ? const Center(
                      child: Text(
                        'Không tìm thấy lời. Thử bớt tên ca sĩ hoặc sửa '
                        'lại tên bài.',
                        textAlign: TextAlign.center,
                      ),
                    )
                  : ListView.builder(
                      itemCount: results.length,
                      itemBuilder: (context, index) {
                        final result = results[index];
                        final first = result.$1.lyrics
                            .split('\n')
                            .firstWhere((l) => l.trim().isNotEmpty);
                        final good = result.$2?.good ?? false;
                        return ListTile(
                          leading: Icon(
                            good
                                ? Icons.check_circle_rounded
                                : Icons.lyrics_outlined,
                            color: good ? AppColors.orange : AppColors.muted,
                          ),
                          title: Text(
                            result.$1.track,
                            style: const TextStyle(fontWeight: FontWeight.w600),
                          ),
                          subtitle: Text(
                            '${_describe(result)}\n$first',
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                          ),
                          isThreeLine: true,
                          onTap: () => Navigator.pop(context, result),
                        );
                      },
                    ),
            ),
          ],
        ),
      ),
    );
  }
}
