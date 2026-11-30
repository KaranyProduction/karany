import 'package:material_ui/material_ui.dart';

import 'karaoke_screen.dart';
import 'queue_screen.dart';
import 'song_queue.dart';
import 'song_cache.dart';
import 'ui/glass.dart';
import 'ui/theme.dart';
import 'youtube.dart';
import 'youtube_video_screen.dart';

String formatDuration(Duration duration) {
  final seconds = (duration.inSeconds % 60).toString().padLeft(2, '0');
  final minutes = duration.inMinutes % 60;
  if (duration.inHours == 0) return '$minutes:$seconds';
  return '${duration.inHours}:${minutes.toString().padLeft(2, '0')}:$seconds';
}

/// Shows which video a link points to before the app downloads it.
class YoutubeScreen extends StatefulWidget {
  const YoutubeScreen({super.key, required this.url});

  final String url;

  @override
  State<YoutubeScreen> createState() => _YoutubeScreenState();
}

class _YoutubeScreenState extends State<YoutubeScreen> {
  YoutubeVideo? _video;
  String? _error;

  /// Karaoke was already made from this video.
  bool _made = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() => _error = null);
    try {
      final video = await youtubeInfo(widget.url);
      final made = await _cachedTitle() != null;
      if (mounted) {
        setState(() {
          _video = video;
          _made = made;
        });
      }
    } on StateError catch (error) {
      // Offline, a song already made opens without the video details.
      final title = await _cachedTitle();
      if (!mounted) return;
      if (title != null) {
        Navigator.of(context).pushReplacement(
          MaterialPageRoute<void>(
            builder: (_) => KaraokeScreen(source: widget.url, title: title),
          ),
        );
      } else {
        setState(() => _error = error.message);
      }
    }
  }

  void _open(Widget screen) =>
      Navigator.of(context)
          .push(MaterialPageRoute<void>(builder: (_) => screen));

  /// Karaoke videos play as they are; anything else is made into karaoke.
  /// The other choice stays a tap away in case the title misleads.
  List<Widget> _actions(YoutubeVideo video) {
    void play() =>
        _open(YoutubeVideoScreen(url: widget.url, title: video.title));
    void make() => _open(KaraokeScreen(source: widget.url, title: video.title));
    Widget queue(QueueKind kind) => TextButton.icon(
      onPressed: () => addToQueue(
        context,
        QueueItem(source: widget.url, title: video.title, kind: kind),
      ),
      icon: const Icon(Icons.playlist_add_rounded),
      label: const Text('Thêm vào hàng đợi'),
    );
    if (isKaraokeVideo(video.title) && !_made) {
      return [
        FilledButton.icon(
          onPressed: play,
          icon: const Icon(Icons.play_arrow_rounded),
          label: const Text('Phát video karaoke'),
        ),
        const SizedBox(height: 8),
        TextButton.icon(
          onPressed: make,
          icon: const Icon(Icons.graphic_eq_rounded),
          label: const Text('Không phải karaoke? Tách lời'),
        ),
        queue(QueueKind.video),
      ];
    }
    return [
      FilledButton.icon(
        onPressed: make,
        icon: const Icon(Icons.mic_rounded),
        label: Text(_made ? 'Mở karaoke đã tạo' : 'Tạo karaoke'),
      ),
      const SizedBox(height: 8),
      TextButton.icon(
        onPressed: play,
        icon: const Icon(Icons.smart_display_rounded),
        label: const Text('Đã là video karaoke? Phát video'),
      ),
      queue(QueueKind.karaoke),
    ];
  }

  Future<String?> _cachedTitle() async {
    try {
      return await cachedYoutubeTitle(await youtubeId(widget.url));
    } on Object {
      return null;
    }
  }

  @override
  Widget build(BuildContext context) {
    final video = _video;
    final text = Theme.of(context).textTheme;
    return GlassScaffold(
      title: const Text('Video YouTube'),
      body: video == null
          ? Center(
              child: Padding(
                padding: const EdgeInsets.all(24),
                child: GlassCard(
                  padding: const EdgeInsets.all(28),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      if (_error == null)
                        const CircularProgressIndicator()
                      else
                        const Icon(
                          Icons.error_outline_rounded,
                          size: 44,
                          color: AppColors.coral,
                        ),
                      const SizedBox(height: 16),
                      Text(
                        _error ?? 'Đang đọc thông tin video…',
                        textAlign: TextAlign.center,
                      ),
                      if (_error != null) ...[
                        const SizedBox(height: 16),
                        FilledButton(
                          onPressed: _load,
                          child: const Text('Thử lại'),
                        ),
                      ],
                    ],
                  ),
                ),
              ),
            )
          : ListView(
              padding: const EdgeInsets.fromLTRB(24, 72, 24, 24),
              children: [
                const Center(
                  child: OrangeTile(
                    icon: Icons.smart_display_rounded,
                    size: 132,
                  ),
                ),
                const SizedBox(height: 28),
                Text(
                  video.title,
                  textAlign: TextAlign.center,
                  style: text.headlineSmall?.copyWith(
                    fontWeight: FontWeight.w700,
                  ),
                ),
                const SizedBox(height: 6),
                Text(
                  [
                    if (video.uploader.isNotEmpty) video.uploader,
                    formatDuration(video.duration),
                  ].join(' · '),
                  textAlign: TextAlign.center,
                  style: text.bodyMedium?.copyWith(color: AppColors.muted),
                ),
                const SizedBox(height: 32),
                GlassCard(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      if (video.duration > const Duration(minutes: 15)) ...[
                        Row(
                          children: [
                            const Icon(
                              Icons.battery_alert_rounded,
                              color: AppColors.amber,
                            ),
                            const SizedBox(width: 10),
                            Expanded(
                              child: Text(
                                'Video dài, quá trình tách giọng và nhận diện '
                                'lời sẽ mất nhiều thời gian và pin.',
                                style: text.bodySmall,
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 14),
                      ],
                      ..._actions(video),
                    ],
                  ),
                ),
              ],
            ),
    );
  }
}
