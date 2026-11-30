import 'package:just_audio/just_audio.dart' show ProcessingState;
import 'package:material_ui/material_ui.dart';

import 'karaoke_screen.dart';
import 'now_playing.dart';
import 'song_backdrop.dart';
import 'song_queue.dart';
import 'ui/glass.dart';
import 'ui/theme.dart';
import 'youtube_video_screen.dart';

String _clock(Duration time) {
  final seconds = time.inSeconds;
  return '${seconds ~/ 60}:${(seconds % 60).toString().padLeft(2, '0')}';
}

/// The song being sung, at the bottom of every other screen, as music apps
/// show it: tap to go back to it, play or pause, or close it. Hidden while
/// the karaoke screen itself is open.
class NowPlayingBar extends StatelessWidget {
  const NowPlayingBar({super.key});

  @override
  Widget build(BuildContext context) {
    final now = NowPlaying.instance;
    return ListenableBuilder(
      listenable: now,
      builder: (context, _) {
        final session = now.session;
        final video = now.pendingVideo;
        if (now.screens > 0 || (session == null && video == null)) {
          return const SizedBox.shrink();
        }
        // Its time and progress update several times a second.
        return RepaintBoundary(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(12, 4, 12, 8),
            child: GlassCard(
              strong: true,
              radius: 20,
              padding: EdgeInsets.zero,
              onTap: () => _open(context, session, video),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Padding(
                    padding: const EdgeInsets.fromLTRB(10, 8, 4, 8),
                    child: Row(
                      children: [
                        if (session != null)
                          CoverThumbnail(cover: session.cover, height: 44)
                        else
                          const OrangeTile(icon: Icons.smart_display_rounded),
                        const SizedBox(width: 12),
                        Expanded(
                          child: _Details(session: session, video: video),
                        ),
                        ..._actions(context, session, video),
                      ],
                    ),
                  ),
                  // Inside the card's rounded edge, not across it.
                  if (session != null && session.playable)
                    Padding(
                      padding: const EdgeInsets.fromLTRB(14, 0, 14, 10),
                      child: _Progress(session: session),
                    ),
                ],
              ),
            ),
          ),
        );
      },
    );
  }

  void _open(BuildContext context, KaraokeSession? session, QueueItem? video) {
    final now = NowPlaying.instance;
    final Widget screen;
    if (session != null) {
      screen = KaraokeScreen(
        source: session.source,
        title: session.title,
        artist: session.artist,
      );
    } else {
      final item = now.takeVideo();
      if (item == null) return;
      screen = YoutubeVideoScreen(url: item.source, title: item.title);
    }
    Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => screen));
  }

  List<Widget> _actions(
    BuildContext context,
    KaraokeSession? session,
    QueueItem? video,
  ) {
    final now = NowPlaying.instance;
    if (video != null) {
      return [
        IconButton(
          tooltip: 'Phát video',
          icon: const Icon(Icons.play_arrow_rounded),
          onPressed: () => _open(context, null, video),
        ),
        IconButton(
          tooltip: 'Bỏ qua',
          icon: const Icon(Icons.close_rounded),
          onPressed: now.takeVideo,
        ),
      ];
    }
    if (now.countdown != null) {
      return [
        IconButton(
          tooltip: 'Hát luôn',
          icon: const Icon(Icons.skip_next_rounded),
          onPressed: now.advance,
        ),
        IconButton(
          tooltip: 'Ở lại',
          icon: const Icon(Icons.close_rounded),
          onPressed: now.stay,
        ),
      ];
    }
    return [
      if (session!.playable) PlayButton(session: session, size: 40),
      IconButton(
        tooltip: 'Tắt bài',
        icon: const Icon(Icons.close_rounded),
        onPressed: now.close,
      ),
    ];
  }
}

/// Title and what the song is doing.
class _Details extends StatelessWidget {
  const _Details({required this.session, required this.video});

  final KaraokeSession? session;
  final QueueItem? video;

  @override
  Widget build(BuildContext context) {
    final now = NowPlaying.instance;
    final text = Theme.of(context).textTheme;
    final small = text.bodySmall?.copyWith(color: AppColors.muted);
    final s = session;
    final countdown = now.countdown;
    Widget detail;
    if (s == null) {
      detail = Text('Video karaoke tiếp theo, chạm để phát', style: small);
    } else if (countdown != null) {
      final next = SongQueue.instance.next;
      detail = Text(
        'Bài tiếp theo sau $countdown giây'
        '${next == null ? '' : ': ${next.title}'}',
        style: small?.copyWith(color: AppColors.orange),
      );
    } else if (s.error != null) {
      detail = Text(s.error!, style: small?.copyWith(color: AppColors.coral));
    } else if (!s.playable) {
      detail = Text(s.status, style: small);
    } else {
      detail = StreamBuilder<Duration>(
        stream: s.player.positionStream,
        builder: (context, position) {
          final at = position.data ?? Duration.zero;
          final length = s.player.duration;
          return Text(
            [
              s.player.processingState == ProcessingState.completed
                  ? 'Đã hết bài'
                  : s.player.playing
                  ? 'Đang hát'
                  : 'Tạm dừng',
              length == null ? _clock(at) : '${_clock(at)} / ${_clock(length)}',
            ].join(' · '),
            style: small,
          );
        },
      );
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(
          s?.title ?? video?.title ?? '',
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: const TextStyle(fontWeight: FontWeight.w600),
        ),
        const SizedBox(height: 2),
        DefaultTextStyle.merge(
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          child: detail,
        ),
      ],
    );
  }
}

/// A thin line along the top of the bar showing how far the song is.
class _Progress extends StatelessWidget {
  const _Progress({required this.session});

  final KaraokeSession session;

  @override
  Widget build(BuildContext context) {
    final player = session.player;
    return StreamBuilder<Duration>(
      stream: player.positionStream,
      builder: (context, position) {
        final length = player.duration?.inMilliseconds ?? 0;
        final at = (position.data ?? Duration.zero).inMilliseconds;
        return LinearProgressIndicator(
          value: length > 0 ? (at / length).clamp(0.0, 1.0) : 0,
          minHeight: 3,
          borderRadius: BorderRadius.circular(2),
          backgroundColor: AppColors.edge,
        );
      },
    );
  }
}
