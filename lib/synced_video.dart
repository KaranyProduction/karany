import 'dart:async';
import 'dart:io';

import 'package:just_audio/just_audio.dart';
import 'package:material_ui/material_ui.dart';
import 'package:video_player/video_player.dart';

/// A downloaded karaoke video, muted, following [player], which plays its
/// sound (so the key can change). The video only shows the lyrics drawn on
/// it; the audio player leads and the picture is moved to it when they
/// drift apart.
class SyncedVideo extends StatefulWidget {
  const SyncedVideo({super.key, required this.file, required this.player});

  final File file;
  final AudioPlayer player;

  @override
  State<SyncedVideo> createState() => _SyncedVideoState();
}

/// Further apart than this, the picture jumps to the sound.
const _maxDriftMs = 250;

class _SyncedVideoState extends State<SyncedVideo> {
  late final VideoPlayerController _video = VideoPlayerController.file(
    widget.file,
    // Muted, it must not take audio focus: that would pause the sound.
    videoPlayerOptions: VideoPlayerOptions(mixWithOthers: true),
  );
  final _subscriptions = <StreamSubscription<Object?>>[];
  bool _ready = false;
  bool _seeking = false;

  @override
  void initState() {
    super.initState();
    _start();
  }

  Future<void> _start() async {
    try {
      await _video.initialize();
      await _video.setVolume(0);
    } on Object {
      return;
    }
    if (!mounted) return;
    setState(() => _ready = true);
    final player = widget.player;
    _subscriptions
      ..add(player.playingStream.listen((_) => _follow()))
      ..add(player.processingStateStream.listen((_) => _follow()))
      ..add(player.positionStream.listen((_) => _sync()));
    await _video.seekTo(player.position);
    _follow();
  }

  /// Plays while the sound plays, and is paused while it waits or stops.
  void _follow() {
    if (!_ready) return;
    final player = widget.player;
    final playing =
        player.playing && player.processingState == ProcessingState.ready;
    if (playing && !_video.value.isPlaying) {
      _video.play();
    } else if (!playing && _video.value.isPlaying) {
      _video.pause();
    }
    if (!playing) _sync(force: true);
  }

  Future<void> _sync({bool force = false}) async {
    if (!_ready || _seeking) return;
    final sound = widget.player.position;
    final drift = (_video.value.position - sound).inMilliseconds.abs();
    if (drift <= _maxDriftMs && !(force && drift > 40)) return;
    _seeking = true;
    try {
      // Aims a little ahead while playing, as seeking takes a moment.
      final ahead = widget.player.playing
          ? const Duration(milliseconds: 120)
          : Duration.zero;
      await _video.seekTo(sound + ahead);
    } finally {
      _seeking = false;
    }
  }

  @override
  void dispose() {
    for (final subscription in _subscriptions) {
      subscription.cancel();
    }
    _video.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final aspect = _ready && _video.value.aspectRatio > 0
        ? _video.value.aspectRatio
        : 16 / 9;
    return AspectRatio(
      aspectRatio: aspect,
      child: ColoredBox(
        color: Colors.black,
        child: _ready
            ? VideoPlayer(_video)
            : const Center(child: CircularProgressIndicator()),
      ),
    );
  }
}
