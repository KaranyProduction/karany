import 'dart:async';
import 'dart:math';

import 'package:audio_service/audio_service.dart';
import 'package:just_audio/just_audio.dart';

import 'app_links.dart';
import 'karaoke_engine.dart' show hideProcessingNotification;
import 'live_song.dart';
import 'now_playing.dart';
import 'song_queue.dart';
import 'ui/theme.dart';

/// Shows the song being sung where Android shows media: a notification with
/// the cover, title and controls, the lock screen, and headset buttons. It
/// also keeps the app playing with the screen off. It follows [NowPlaying]
/// and drives it: next skips through the queue, stop ends the song.
class MediaControls extends BaseAudioHandler with SeekHandler {
  MediaControls._() {
    NowPlaying.instance.addListener(_follow);
    SongQueue.instance.addListener(_broadcast);
  }

  /// Starts the media service. Playback still works if this fails.
  static Future<void> init() async {
    try {
      await AudioService.init(
        builder: MediaControls._,
        config: const AudioServiceConfig(
          androidNotificationChannelId:
              'io.github.karanyproduction.karany.playback',
          androidNotificationChannelName: 'Bài đang hát',
          androidNotificationIcon: 'drawable/ic_stat_karany',
          notificationColor: AppColors.orange,
          // Stays in the foreground while paused: resuming from the
          // notification may not start it again in the background on
          // Android 12+.
          androidStopForegroundOnPause: false,
        ),
      );
    } on Object {
      // No notification or lock screen controls, nothing else lost.
    }
  }

  KaraokeSession? _session;
  final _subscriptions = <StreamSubscription<Object?>>[];
  String? _described;
  KaraokeSession? _handedOver;

  void _follow() {
    final session = NowPlaying.instance.session;
    if (session != _session) {
      for (final subscription in _subscriptions) {
        subscription.cancel();
      }
      _subscriptions.clear();
      _session?.cover.removeListener(_describe);
      _session = session;
      if (session != null) {
        _subscriptions
          ..add(
            session.player.playbackEventStream.listen(
              (_) => _broadcast(),
              onError: (Object _, StackTrace _) {},
            ),
          )
          ..add(session.player.durationStream.listen((_) => _describe()));
        session.cover.addListener(_describe);
      }
    }
    _describe();
    _broadcast();
  }

  /// The notification's title, subtitle, length and cover.
  void _describe() {
    final s = _session;
    if (s == null) {
      _described = null;
      mediaItem.add(null);
      return;
    }
    final subtitle = s.error != null
        ? s.error!
        // Still processing, maybe sung already: say how far it is.
        : !s.playable || s.job != null
        ? s.status
        : s.singer.isNotEmpty
        ? '${s.singer} hát'
        : s.artist.isNotEmpty
        ? s.artist
        : appName;
    final item = MediaItem(
      id: s.source,
      title: s.title,
      artist: subtitle,
      duration: s.player.duration,
      artUri: s.cover.artUri,
    );
    // NowPlaying changes often while processing; only tell Android news.
    final key = [item.title, item.artist, item.duration, item.artUri].join('|');
    if (key == _described) return;
    _described = key;
    mediaItem.add(item);
  }

  /// Play state, position and the buttons that make sense now.
  void _broadcast() {
    final s = _session;
    if (s == null) {
      // Idle ends the media service and removes the notification.
      playbackState.add(
        PlaybackState(processingState: AudioProcessingState.idle),
      );
      return;
    }
    final player = s.player;
    final playing = player.playing;
    // Singing before processing ended: Android now shows this notification
    // and keeps the app running, so one notification is enough.
    if (playing && s.job != null && _handedOver != s) {
      _handedOver = s;
      hideProcessingNotification();
    }
    final next = SongQueue.instance.next != null;
    final controls = [
      if (s.playable) playing ? MediaControl.pause : MediaControl.play,
      if (next) MediaControl.skipToNext,
      MediaControl.stop,
    ];
    playbackState.add(
      PlaybackState(
        controls: controls,
        systemActions: const {MediaAction.seek},
        androidCompactActionIndices: [
          for (var i = 0; i < min(controls.length, 2); i++) i,
        ],
        processingState: _state(s),
        playing: playing,
        updatePosition: player.position,
        bufferedPosition: player.bufferedPosition,
        speed: player.speed,
      ),
    );
  }

  AudioProcessingState _state(KaraokeSession s) {
    // Still processing: loading keeps the service and notification up.
    if (!s.playable) return AudioProcessingState.loading;
    return switch (s.player.processingState) {
      ProcessingState.idle ||
      ProcessingState.loading => AudioProcessingState.loading,
      ProcessingState.buffering => AudioProcessingState.buffering,
      ProcessingState.ready => AudioProcessingState.ready,
      ProcessingState.completed => AudioProcessingState.completed,
    };
  }

  @override
  Future<void> play() async {
    final s = _session;
    if (s != null && s.playable && !s.player.playing) await s.togglePlay();
  }

  @override
  Future<void> pause() async => _session?.player.pause();

  @override
  Future<void> seek(Duration position) async {
    final s = _session;
    if (s == null || !s.playable) return;
    // While processing, only what is ready can be reached.
    final live = s.live;
    if (s.early && live != null) {
      final reach = max(0, live.readyMs.value - LiveSong.margin);
      position = Duration(milliseconds: min(position.inMilliseconds, reach));
    }
    await s.player.seek(position);
  }

  @override
  Future<void> skipToNext() async => NowPlaying.instance.advance();

  @override
  Future<void> stop() async => NowPlaying.instance.close();

  /// Swiping the app away ends the song, as music apps do.
  @override
  Future<void> onTaskRemoved() => stop();
}
