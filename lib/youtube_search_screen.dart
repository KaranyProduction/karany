import 'dart:async';

import 'package:material_ui/material_ui.dart';

import 'karaoke_screen.dart';
import 'queue_screen.dart';
import 'search_history.dart';
import 'song_queue.dart';
import 'song_cache.dart';
import 'ui/glass.dart';
import 'ui/theme.dart';
import 'youtube.dart';
import 'youtube_screen.dart';
import 'youtube_video_screen.dart';

/// Words added to the search to find other versions of a song.
/// "karaoke" finds karaoke videos, which play as they are.
const searchHints = ['karaoke', 'remix', 'cover', 'live'];

/// What to search YouTube for: [text] with [hint] added unless it already
/// has that word.
String youtubeQuery(String text, String? hint) {
  final query = text.trim().replaceAll(RegExp(r'\s+'), ' ');
  if (hint == null || query.isEmpty) return query;
  final words = query.toLowerCase().split(' ');
  return words.contains(hint) ? query : '$query $hint';
}

/// Songs on the device matching a search, as tiles to show.
typedef LocalSongs = List<Widget> Function(BuildContext context, String query);

/// Searches YouTube for songs, or opens a pasted link; the songs on the
/// device that match are one tap away.
class YoutubeSearchScreen extends StatefulWidget {
  const YoutubeSearchScreen({super.key, this.copiedLink, this.local});

  /// A YouTube link on the clipboard, offered above the results.
  final String? copiedLink;

  /// The songs on the device matching a query; all of them for an empty
  /// one. Without it, YouTube alone is searched.
  final LocalSongs? local;

  @override
  State<YoutubeSearchScreen> createState() => _YoutubeSearchScreenState();
}

class _YoutubeSearchScreenState extends State<YoutubeSearchScreen> {
  final _text = TextEditingController();
  String? _hint;

  /// Showing the songs on the device instead of YouTube.
  bool _onDevice = false;
  List<YoutubeResult> _results = [];
  bool _more = false, _searching = false, _loadingMore = false;
  String? _error;
  Set<String> _made = {};

  // Answers to an older search are dropped.
  int _search = 0;

  // Typing searches once the user pauses this long, not on every key.
  static const _typingPause = Duration(seconds: 1);
  Timer? _typing;

  /// What the last search asked for, so a pause does not repeat it.
  String? _lastQuery;

  @override
  void initState() {
    super.initState();
    _loadMade();
    SearchHistory.instance.load();
  }

  @override
  void dispose() {
    _typing?.cancel();
    _text.dispose();
    super.dispose();
  }

  Future<void> _loadMade() async {
    try {
      final made = await cachedYoutubeIds();
      if (mounted) setState(() => _made = made);
    } on Object {
      // Only marks results; search works without it.
    }
  }

  void _onChanged(String text) {
    _typing?.cancel();
    // A pasted link opens on Enter instead, not by itself while typing.
    if (text.trim().length < 2 || findYoutubeLink(text) != null) return;
    // On the device, the list filters as typed; YouTube waits until shown.
    if (_onDevice) return;
    _typing = Timer(_typingPause, () => _run(typing: true));
  }

  void _submit() {
    _typing?.cancel();
    final link = findYoutubeLink(_text.text);
    if (link != null) {
      _openLink(link);
      return;
    }
    if (_onDevice) {
      FocusScope.of(context).unfocus();
      return;
    }
    _run();
  }

  /// Searches for what is typed. While [typing], the keyboard stays up and
  /// an unchanged query is not searched again.
  Future<void> _run({bool typing = false}) async {
    final query = youtubeQuery(_text.text, _hint);
    if (query.isEmpty || (typing && query == _lastQuery)) return;
    _lastQuery = query;
    // What was typed, without the hint, to search again later.
    SearchHistory.instance.add(_text.text);
    if (!typing) FocusScope.of(context).unfocus();
    final search = ++_search;
    setState(() {
      _searching = true;
      _error = null;
      _results = [];
      _more = false;
    });
    try {
      final page = await searchYoutube(query);
      if (!mounted || search != _search) return;
      setState(() {
        _results = page.items;
        _more = page.more;
      });
      // Pages with only shorts or long mixes filter to nothing.
      if (page.items.length < 8 && page.more) _loadMore();
    } on StateError catch (error) {
      if (mounted && search == _search) setState(() => _error = error.message);
    } finally {
      if (mounted && search == _search) setState(() => _searching = false);
    }
  }

  Future<void> _loadMore() async {
    if (_loadingMore || !_more) return;
    final search = _search;
    setState(() => _loadingMore = true);
    try {
      final page = await searchYoutubeMore();
      if (!mounted || search != _search) return;
      final seen = {for (final r in _results) r.id};
      setState(() {
        _results = [..._results, ...page.items.where((r) => seen.add(r.id))];
        _more = page.more;
      });
    } on StateError {
      // The user can scroll again to retry.
    } finally {
      if (mounted && search == _search) setState(() => _loadingMore = false);
    }
  }

  void _pickHint(String hint) {
    _typing?.cancel();
    setState(() => _hint = _hint == hint ? null : hint);
    if (_text.text.trim().isNotEmpty && findYoutubeLink(_text.text) == null) {
      _run();
    }
  }

  void _openLink(String link) {
    Navigator.of(
      context,
    ).push(MaterialPageRoute<void>(builder: (_) => YoutubeScreen(url: link)));
  }

  /// Karaoke videos play as they are, unless the user already made
  /// karaoke from that video, which then opens.
  bool _playsVideo(YoutubeResult result) =>
      isKaraokeVideo(result.title) && !_made.contains(result.id);

  QueueItem _queued(YoutubeResult result) => QueueItem(
    source: result.url,
    title: result.title,
    kind: _playsVideo(result) ? QueueKind.video : QueueKind.karaoke,
  );

  /// Sings [result], or with songs queued or playing, asks where it goes.
  Future<void> _open(YoutubeResult result) => singOrQueue(
    context,
    _queued(result),
    singNow: () async {
      await Navigator.of(context).push(
        MaterialPageRoute<void>(
          builder: (_) => _playsVideo(result)
              ? YoutubeVideoScreen(url: result.url, title: result.title)
              : KaraokeScreen(source: result.url, title: result.title),
        ),
      );
      _loadMade();
    },
  );

  /// Clears the search to type a new one.
  void _clear() {
    _typing?.cancel();
    _text.clear();
    setState(() {
      _search++;
      _lastQuery = null;
      _results = [];
      _more = false;
      _searching = false;
      _error = null;
    });
  }

  @override
  Widget build(BuildContext context) {
    final copied = widget.copiedLink;
    return GlassScaffold(
      // Results fill a grid on tablets.
      maxWidth: GlassScaffold.wideWidth,
      title: const Text('Tìm bài hát'),
      body: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const SizedBox(height: 8),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: TextField(
              onTapOutside: hideKeyboard,
              controller: _text,
              autofocus: copied == null,
              textInputAction: TextInputAction.search,
              onChanged: _onChanged,
              onSubmitted: (_) => _submit(),
              decoration: InputDecoration(
                prefixIcon: const Icon(Icons.search_rounded),
                hintText: 'Tên bài hát, nghệ sĩ hoặc link YouTube',
                // Typing searches by itself, so the field only needs a way
                // to start over.
                suffixIcon: ValueListenableBuilder<TextEditingValue>(
                  valueListenable: _text,
                  builder: (context, value, _) => value.text.isEmpty
                      ? const SizedBox.shrink()
                      : IconButton(
                          tooltip: 'Xóa',
                          icon: const Icon(Icons.close_rounded),
                          onPressed: _clear,
                        ),
                ),
              ),
            ),
          ),
          const SizedBox(height: 10),
          if (widget.local case final local?)
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
              child: ListenableBuilder(
                listenable: _text,
                builder: (context, _) {
                  final found = local(context, _text.text.trim()).length;
                  return SegmentedButton<bool>(
                    showSelectedIcon: false,
                    style: SegmentedButton.styleFrom(
                      visualDensity: VisualDensity.compact,
                      selectedBackgroundColor: AppColors.orange,
                      selectedForegroundColor: AppColors.onOrange,
                    ),
                    segments: [
                      const ButtonSegment(
                        value: false,
                        icon: Icon(Icons.smart_display_rounded),
                        label: Text('YouTube'),
                      ),
                      ButtonSegment(
                        value: true,
                        icon: const Icon(Icons.library_music_rounded),
                        label: Text('Trong máy · $found'),
                      ),
                    ],
                    selected: {_onDevice},
                    onSelectionChanged: (picked) {
                      _typing?.cancel();
                      setState(() => _onDevice = picked.single);
                      // Back on YouTube: search what was typed meanwhile.
                      if (!_onDevice) _run(typing: true);
                    },
                  );
                },
              ),
            ),
          if (!_onDevice)
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16),
              child: Wrap(
                spacing: 8,
                children: [
                  for (final hint in searchHints)
                    ChoiceChip(
                      label: Text(hint),
                      selected: _hint == hint,
                      onSelected: (_) => _pickHint(hint),
                    ),
                ],
              ),
            ),
          if (copied != null) ...[
            const SizedBox(height: 12),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16),
              child: GlassCard(
                padding: const EdgeInsets.symmetric(
                  horizontal: 16,
                  vertical: 12,
                ),
                onTap: () => _openLink(copied),
                child: Row(
                  children: [
                    const Icon(Icons.link_rounded, color: AppColors.orange),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          const Text(
                            'Mở link vừa sao chép',
                            style: TextStyle(fontWeight: FontWeight.w600),
                          ),
                          Text(
                            copied,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: Theme.of(context).textTheme.bodySmall
                                ?.copyWith(color: AppColors.muted),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ],
          const SizedBox(height: 8),
          Expanded(
            // Recent searches show while the field is empty.
            child: ListenableBuilder(
              listenable: Listenable.merge([_text, SearchHistory.instance]),
              builder: (context, _) => _body(context),
            ),
          ),
        ],
      ),
    );
  }

  /// Searches for [text] from the history.
  void _searchAgain(String text) {
    _typing?.cancel();
    _text.value = TextEditingValue(
      text: text,
      selection: TextSelection.collapsed(offset: text.length),
    );
    _run();
  }

  Widget _history(BuildContext context, List<String> searches) {
    final small = Theme.of(context).textTheme.bodySmall;
    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 4, 16, 24),
      children: [
        Row(
          children: [
            Expanded(
              child: Text(
                'Tìm gần đây',
                style: small?.copyWith(color: AppColors.muted),
              ),
            ),
            TextButton(
              onPressed: SearchHistory.instance.clear,
              child: const Text('Xóa hết'),
            ),
          ],
        ),
        GlassCard(
          padding: EdgeInsets.zero,
          child: Column(
            children: [
              for (final search in searches)
                ListTile(
                  leading: const Icon(Icons.history_rounded),
                  title: Text(
                    search,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                  trailing: IconButton(
                    tooltip: 'Bỏ khỏi lịch sử',
                    icon: const Icon(Icons.close_rounded, size: 20),
                    onPressed: () => SearchHistory.instance.remove(search),
                  ),
                  onTap: () => _searchAgain(search),
                ),
            ],
          ),
        ),
      ],
    );
  }

  /// The matching songs on the device.
  Widget _localBody(BuildContext context, LocalSongs local) {
    final tiles = local(context, _text.text.trim());
    if (tiles.isEmpty) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(32),
          child: Text(
            _text.text.trim().isEmpty
                ? 'Chưa có nhạc trên máy.'
                : 'Không có bài nào trong máy khớp.',
            textAlign: TextAlign.center,
            style: const TextStyle(color: AppColors.muted),
          ),
        ),
      );
    }
    return SongList(
      itemCount: tiles.length,
      rowHeight: 76,
      itemBuilder: (context, index) => tiles[index],
    );
  }

  Widget _body(BuildContext context) {
    if (widget.local case final local? when _onDevice) {
      return _localBody(context, local);
    }
    final searches = SearchHistory.instance.value;
    if (_text.text.trim().isEmpty && searches.isNotEmpty) {
      return _history(context, searches);
    }
    if (_searching) return const Center(child: CircularProgressIndicator());
    final error = _error;
    if (error != null) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(error, textAlign: TextAlign.center),
              const SizedBox(height: 16),
              FilledButton(onPressed: _run, child: const Text('Thử lại')),
            ],
          ),
        ),
      );
    }
    if (_results.isEmpty) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(32),
          child: Text(
            _search == 0
                ? 'Tìm bài hát trên YouTube, hoặc dán link video.'
                : 'Không tìm thấy bài nào. Thử từ khóa khác.',
            textAlign: TextAlign.center,
            style: const TextStyle(color: AppColors.muted),
          ),
        ),
      );
    }
    return SongList(
      itemCount: _results.length,
      // Thumbnail, two lines of title, details and a label, with padding.
      rowHeight: 104,
      cellWidth: 420,
      footer: _more
          ? const Padding(
              padding: EdgeInsets.all(16),
              child: Center(child: CircularProgressIndicator()),
            )
          : null,
      itemBuilder: (context, index) {
        if (index >= _results.length - 3) {
          WidgetsBinding.instance.addPostFrameCallback((_) => _loadMore());
        }
        final result = _results[index];
        return _ResultTile(
          result: result,
          made: _made.contains(result.id),
          video: _playsVideo(result),
          onTap: () => _open(result),
          onQueue: () => addToQueue(context, _queued(result)),
        );
      },
    );
  }
}

class _ResultTile extends StatelessWidget {
  const _ResultTile({
    required this.result,
    required this.made,
    required this.video,
    required this.onQueue,
    required this.onTap,
  });

  final YoutubeResult result;
  final bool made;

  /// Plays as a karaoke video instead of being made into karaoke.
  final bool video;
  final VoidCallback onTap;
  final VoidCallback onQueue;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final details = [
      if (result.uploader.isNotEmpty) result.uploader,
      if (formatViews(result.views).isNotEmpty) formatViews(result.views),
    ].join(' · ');
    return GlassCard(
      padding: const EdgeInsets.all(8),
      radius: 18,
      onTap: onTap,
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          ClipRRect(
            borderRadius: BorderRadius.circular(12),
            child: SizedBox(
              width: 136,
              height: 76.5,
              child: Stack(
                fit: StackFit.expand,
                children: [
                  if (result.thumbnail.isEmpty)
                    const _NoThumbnail()
                  else
                    Image.network(
                      result.thumbnail,
                      fit: BoxFit.cover,
                      // Decode at list size; full thumbnails cost memory.
                      cacheWidth: 272,
                      errorBuilder: (_, _, _) => const _NoThumbnail(),
                    ),
                  Positioned(
                    right: 4,
                    bottom: 4,
                    child: DecoratedBox(
                      decoration: BoxDecoration(
                        color: const Color(0xCC000000),
                        borderRadius: BorderRadius.circular(6),
                      ),
                      child: Padding(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 5,
                          vertical: 1,
                        ),
                        child: Text(
                          formatDuration(result.duration),
                          style: text.labelSmall?.copyWith(color: Colors.white),
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  result.title,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: text.bodyMedium?.copyWith(fontWeight: FontWeight.w600),
                ),
                const SizedBox(height: 4),
                Text(
                  details,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: text.bodySmall?.copyWith(color: AppColors.muted),
                ),
                if (made || video) ...[
                  const SizedBox(height: 4),
                  Row(
                    children: [
                      Icon(
                        made
                            ? Icons.check_circle_rounded
                            : Icons.subtitles_rounded,
                        size: 14,
                        color: AppColors.orange,
                      ),
                      const SizedBox(width: 4),
                      Text(
                        made ? 'Đã tạo karaoke' : 'Video karaoke, phát ngay',
                        style: text.labelSmall?.copyWith(
                          color: AppColors.orange,
                        ),
                      ),
                    ],
                  ),
                ],
              ],
            ),
          ),
          IconButton(
            tooltip: 'Thêm vào hàng đợi',
            icon: const Icon(
              Icons.playlist_add_rounded,
              color: AppColors.muted,
            ),
            onPressed: onQueue,
          ),
        ],
      ),
    );
  }
}

class _NoThumbnail extends StatelessWidget {
  const _NoThumbnail();

  @override
  Widget build(BuildContext context) => const ColoredBox(
    color: AppColors.glassStrong,
    child: Icon(Icons.smart_display_rounded, color: AppColors.muted),
  );
}
