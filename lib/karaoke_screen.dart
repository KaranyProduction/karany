import 'dart:async';
import 'dart:io';
import 'dart:math';

import 'package:material_ui/material_ui.dart';
import 'package:just_audio/just_audio.dart';

import 'cancel.dart';
import 'karaoke_engine.dart';
import 'karaoke_line.dart';
import 'live_song.dart';
import 'lyrics_align.dart';
import 'lyrics_screen.dart';
import 'lyrics_search.dart';
import 'lyrics_search_sheet.dart';
import 'lyrics_store.dart';
import 'queue_screen.dart';
import 'song_backdrop.dart';
import 'song_queue.dart';
import 'ui/glass.dart';
import 'ui/theme.dart';
import 'youtube.dart' show isYoutubeLink;
import 'youtube_video_screen.dart';

class KaraokeScreen extends StatefulWidget {
  const KaraokeScreen({
    super.key,
    required this.source,
    required this.title,
    this.artist = '',
    this.autoplay = false,
  });
  final String source, title;

  /// The singer, when known, to search lyrics with.
  final String artist;

  /// Start playing as soon as the song can be sung, as songs from the queue
  /// do.
  final bool autoplay;
  @override
  State<KaraokeScreen> createState() => _KaraokeState();
}

/// Height the two lyric places need: three 26 px lines each at 1.3 line
/// height, the gap between them and the countdown above, with some air.
const _lyricsHeight = 2 * 3 * 26 * 1.3 + 20 + 32 + 40;

class _KaraokeState extends State<KaraokeScreen> {
  final player = AudioPlayer();
  late final cover = SongCover(widget.source);
  String status = 'Đang chuẩn bị…';
  String? error;
  Directory? song;
  List<TimedText> lyrics = [];
  bool vocal = false, switching = false;
  CancelToken? job;
  LyricsSource? lyricsFrom;
  bool lookingUp = false;

  /// The song while it is still processed, sung from what is ready. It stays
  /// the player's source after processing until the stems are switched.
  LiveSong? live;

  /// The song ended and another is queued: the next-up card shows.
  bool nextUp = false;
  StreamSubscription<ProcessingState>? ended;

  /// Whether the song is being sung before processing finished.
  bool get early => song == null && live != null;

  void onLiveChanged() {
    if (mounted) setState(() {});
    if (live?.playable.value ?? false) startOnce();
  }

  bool started = false;

  /// Plays once, for [KaraokeScreen.autoplay].
  void startOnce() {
    if (!widget.autoplay || started || !mounted) return;
    started = true;
    player.play();
  }

  void closeLive() {
    final current = live;
    if (current == null) return;
    live = null;
    current.playable.removeListener(onLiveChanged);
    player.stop();
    current.dispose();
  }

  /// What to search lyrics online with: "Title - Artist" when the artist is
  /// known, which lyricsQueries() also tries part by part.
  String get searchTitle => widget.artist.isEmpty
      ? widget.title
      : '${widget.title} - ${widget.artist}';
  @override
  void initState() {
    super.initState();
    keepScreenOn(true);
    ended = player.processingStateStream.listen((state) {
      if (state == ProcessingState.completed &&
          SongQueue.instance.next != null &&
          mounted) {
        setState(() => nextUp = true);
      }
    });
    prepare();
  }

  Future<void> prepare() async {
    closeLive();
    final queue = SongQueue.instance;
    queue.foregroundStarted(widget.source);
    // The queue may already be preparing this song: take that over.
    final current =
        queue.adopt(widget.source) ?? SongJob(widget.source, widget.title);
    final token = current.cancel;
    void showStatus() {
      if (mounted && !token.isCancelled) {
        setState(() => status = current.status.value);
      }
    }

    void takeLive() {
      final song = current.live.value;
      if (song == null || live == song || current.finished) return;
      if (!mounted || token.isCancelled) return;
      current.adopted = true;
      song.playable.addListener(onLiveChanged);
      setState(() => live = song);
      player.setAudioSource(song.source).ignore();
    }

    current.adopted = true;
    current.status.addListener(showStatus);
    current.live.addListener(takeLive);
    setState(() {
      error = null;
      job = token;
      status = current.status.value;
    });
    takeLive();
    try {
      final dir = await current.done;
      if (!mounted) return;
      final lines = await readLyrics(dir);
      final from = await lyricsSource(dir);
      if (!mounted) return;
      // A live song keeps playing; it already holds the whole backing track.
      if (live == null) await player.setFilePath('${dir.path}/music.m4a');
      startOnce();
      if (mounted) {
        setState(() {
          song = dir;
          lyrics = lines;
          lyricsFrom = from;
        });
        cover.attach(dir);
        // Recognized lyrics are often wrong; look for the real ones once.
        if (from == null) lookUpLyrics();
      }
    } catch (e) {
      if (mounted) {
        closeLive();
        setState(() => error = e is StateError ? e.message : e.toString());
      }
    } finally {
      current.status.removeListener(showStatus);
      current.live.removeListener(takeLive);
      queue.foregroundFinished();
      if (mounted) setState(() => job = null);
    }
  }

  void say(String message) =>
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(message)));

  Future<void> reloadLyrics() async {
    final lines = await readLyrics(song!);
    final from = await lyricsSource(song!);
    if (!mounted) return;
    setState(() {
      lyrics = lines;
      lyricsFrom = from;
    });
  }

  String describe(LyricsChoice choice) =>
      'Đã dùng lời "${choice.match.track}" của ${choice.match.artist}'
      '${choice.synced ? ' với mốc thời gian có sẵn' : ''}.';

  Future<void> lookUpLyrics() async {
    setState(() => lookingUp = true);
    try {
      final choice = await findLyricsOnline(
        song!,
        searchTitle,
        player.duration,
      );
      await reloadLyrics();
      if (choice != null && mounted) say(describe(choice));
    } on Object {
      // Offline or LRCLIB unreachable: keep recognized lyrics, retry later.
    } finally {
      if (mounted) setState(() => lookingUp = false);
    }
  }

  Future<void> pickOnline() async {
    final recognized = await recognizedLyrics(song!);
    if (!mounted) return;
    final picked = await pickLyricsOnline(
      context,
      searchTitle,
      player.duration,
      recognized: recognized,
    );
    if (picked == null || !mounted) return;
    final (match, fit) = picked;
    if (fit != null && !fit.good) {
      final keep = await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          content: Text(
            'Lời "${match.track}" khớp kém với giọng hát (${(fit.heard * 100).round()}%), '
            'có thể là bài khác. Vẫn dùng?',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: const Text('Thôi'),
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
    setState(() => lookingUp = true);
    try {
      final choice = await useLyrics(song!, match, player.duration);
      await reloadLyrics();
      if (mounted) say(describe(choice));
    } finally {
      if (mounted) setState(() => lookingUp = false);
    }
  }

  Future<void> useRecognized() async {
    await restoreRecognized(song!);
    await reloadLyrics();
    if (mounted) say('Đang dùng lời nhận dạng tự động.');
  }

  /// Where the lyrics come from, with what the user can do about it.
  Widget lyricsBar(BuildContext context) {
    final from = lyricsFrom;
    final style = Theme.of(context).textTheme.bodySmall;
    final (
      Widget icon,
      String label,
      List<Widget> actions,
    ) = switch (from?.kind) {
      _ when early => (
        const SizedBox.square(
          dimension: 16,
          child: CircularProgressIndicator(strokeWidth: 2),
        ),
        status,
        const <Widget>[],
      ),
      _ when lookingUp => (
        const SizedBox.square(
          dimension: 16,
          child: CircularProgressIndicator(strokeWidth: 2),
        ),
        'Đang tìm lời bài hát trên mạng…',
        const <Widget>[],
      ),
      LyricsKind.online || LyricsKind.onlineSynced => (
        const Icon(Icons.cloud_done_rounded, size: 18, color: AppColors.orange),
        'Lời: ${from!.track} — ${from.artist}',
        [
          TextButton(onPressed: pickOnline, child: const Text('Đổi')),
          TextButton(onPressed: useRecognized, child: const Text('Bỏ')),
        ],
      ),
      LyricsKind.pasted => (
        const Icon(Icons.edit_note_rounded, size: 18, color: AppColors.orange),
        'Lời bạn đã dán',
        [TextButton(onPressed: editLyrics, child: const Text('Sửa'))],
      ),
      _ => (
        const Icon(Icons.graphic_eq_rounded, size: 18, color: AppColors.muted),
        'Lời nhận dạng tự động, có thể sai',
        [TextButton(onPressed: pickOnline, child: const Text('Tìm lời'))],
      ),
    };
    return Row(
      children: [
        icon,
        const SizedBox(width: 8),
        Expanded(
          child: Text(
            label,
            style: style,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
          ),
        ),
        ...actions,
      ],
    );
  }

  Future<void> editLyrics() async {
    final dir = song!;
    final message = await Navigator.of(context).push<String>(
      MaterialPageRoute(
        builder: (_) => LyricsScreen(
          song: dir,
          source: widget.source,
          title: searchTitle,
          length: player.duration,
        ),
      ),
    );
    if (message == null || !mounted) return;
    await reloadLyrics();
    if (mounted) say(message);
  }

  Future<void> changeStem() async {
    final position = player.position;
    final playing = player.playing;
    setState(() => switching = true);
    try {
      await player.pause();
      await player.setFilePath(
        '${song!.path}/${vocal ? 'music' : 'vocals'}.m4a',
        initialPosition: position,
      );
      if (!mounted) return;
      // The player now reads the stored tracks.
      live?.playable.removeListener(onLiveChanged);
      live?.dispose();
      live = null;
      setState(() => vocal = !vocal);
      if (playing) player.play();
    } finally {
      if (mounted) setState(() => switching = false);
    }
  }

  @override
  void dispose() {
    // Leaving the screen stops processing; the next song would wait for it.
    job?.cancel();
    keepScreenOn(false);
    ended?.cancel();
    player.dispose();
    live?.dispose();
    cover.dispose();
    super.dispose();
  }

  String clock(int ms) {
    final seconds = ms ~/ 1000;
    return '${seconds ~/ 60}:${(seconds % 60).toString().padLeft(2, '0')}';
  }

  Widget processing(BuildContext context) {
    final text = Theme.of(context).textTheme;
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: GlassCard(
          padding: const EdgeInsets.all(28),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (error == null) ...[
                CoverThumbnail(cover: cover, height: 112),
                const SizedBox(height: 20),
                const SizedBox(
                  width: 160,
                  child: LinearProgressIndicator(
                    minHeight: 4,
                    borderRadius: BorderRadius.all(Radius.circular(2)),
                  ),
                ),
              ] else
                const Icon(
                  Icons.error_outline_rounded,
                  size: 48,
                  color: AppColors.coral,
                ),
              const SizedBox(height: 20),
              Text(
                error ?? status,
                textAlign: TextAlign.center,
                style: text.titleMedium,
              ),
              const SizedBox(height: 20),
              if (error != null)
                FilledButton.icon(
                  onPressed: prepare,
                  icon: const Icon(Icons.refresh_rounded),
                  label: const Text('Thử lại'),
                )
              else if (job != null)
                OutlinedButton(
                  onPressed: job!.isCancelled
                      ? null
                      : () {
                          job!.cancel();
                          setState(() => status = 'Đang dừng…');
                        },
                  child: const Text('Hủy'),
                ),
            ],
          ),
        ),
      ),
    );
  }

  Widget controls(BuildContext context) {
    return GlassCard(
      strong: true,
      radius: 28,
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 16),
      child: StreamBuilder<Duration>(
        stream: player.positionStream,
        builder: (context, snapshot) {
          final ms = (snapshot.data ?? Duration.zero).inMilliseconds;
          final end = player.duration?.inMilliseconds ?? 0;
          final ready = early ? live!.readyMs.value : end;
          final reach = early ? max(0, ready - LiveSong.margin) : end;
          final small = Theme.of(context).textTheme.bodySmall
              ?.copyWith(color: AppColors.muted);
          return Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Slider(
                value: ms.clamp(0, end).toDouble(),
                max: end > 0 ? end.toDouble() : 1,
                // While processing, only what is ready can be reached. The
                // position stream rebuilds this often enough to follow it.
                secondaryTrackValue: early
                    ? ready.clamp(0, end).toDouble()
                    : null,
                onChanged: end > 0
                    ? (v) => player.seek(
                        Duration(milliseconds: min(v.round(), reach)),
                      )
                    : null,
              ),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 24),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Text(clock(ms), style: small),
                    Text(clock(end), style: small),
                  ],
                ),
              ),
              const SizedBox(height: 8),
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                children: [
                  _RoundAction(
                    hint: vocal ? 'Chuyển sang nhạc nền' : 'Nghe giọng đã tách',
                    label: vocal ? 'Giọng' : 'Beat',
                    icon: vocal
                        ? Icons.record_voice_over_rounded
                        : Icons.music_note_rounded,
                    onTap: switching || early ? null : changeStem,
                  ),
                  StreamBuilder<PlayerState>(
                    stream: player.playerStateStream,
                    builder: (context, state) {
                      final done =
                          state.data?.processingState ==
                          ProcessingState.completed;
                      final playing = player.playing && !done;
                      // Caught up with processing, or loading.
                      final waiting =
                          playing &&
                          (state.data?.processingState ==
                                  ProcessingState.buffering ||
                              state.data?.processingState ==
                                  ProcessingState.loading);
                      return Semantics(
                        label: playing ? 'Tạm dừng' : 'Phát',
                        button: true,
                        excludeSemantics: true,
                        child: SizedBox.square(
                          dimension: 68,
                          child: FilledButton(
                            style: FilledButton.styleFrom(
                              shape: const CircleBorder(),
                              padding: EdgeInsets.zero,
                            ),
                            onPressed: switching
                                ? null
                                : () async {
                                    if (playing) {
                                      await player.pause();
                                    } else {
                                      if (done) {
                                        await player.seek(Duration.zero);
                                      }
                                      await player.play();
                                    }
                                  },
                            child: waiting
                                ? const SizedBox.square(
                                    dimension: 28,
                                    child: CircularProgressIndicator(
                                      strokeWidth: 3,
                                      color: AppColors.onOrange,
                                    ),
                                  )
                                : Icon(
                                    playing
                                        ? Icons.pause_rounded
                                        : Icons.play_arrow_rounded,
                                    size: 36,
                                  ),
                          ),
                        ),
                      );
                    },
                  ),
                  _RoundAction(
                    hint: 'Sửa lời bài hát',
                    label: 'Lời',
                    icon: Icons.lyrics_rounded,
                    onTap: early ? null : editLyrics,
                  ),
                ],
              ),
            ],
          );
        },
      ),
    );
  }

  Widget lyricsView(BuildContext context) {
    final current = live;
    if (early && current != null) {
      // Lines appear as they are recognized.
      return ValueListenableBuilder<List<TimedText>>(
        valueListenable: current.lines,
        builder: (context, lines, _) => lyricsOf(context, lines),
      );
    }
    return lyricsOf(context, lyrics);
  }

  Widget lyricsOf(BuildContext context, List<TimedText> lyrics) {
    final style = Theme.of(context).textTheme.headlineSmall
        ?.copyWith(fontSize: 26, fontWeight: FontWeight.w700, height: 1.3);
    if (lyrics.isEmpty) {
      return Center(
        child: Text(
          early ? 'Đang nhận diện lời…' : 'Chưa nhận diện được lời',
          style: style?.copyWith(color: AppColors.muted),
        ),
      );
    }
    return StreamBuilder<Duration>(
      stream: player.positionStream,
      builder: (context, snapshot) => Padding(
        padding: const EdgeInsets.symmetric(horizontal: 8),
        child: KaraokeLyrics(
          lyrics: lyrics,
          ms: (snapshot.data ?? Duration.zero).inMilliseconds,
          position: () => player.position,
          style: style ?? const TextStyle(fontSize: 26),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return GlassScaffold(
      title: Text(widget.title, maxLines: 1, overflow: TextOverflow.ellipsis),
      actions: [
        const SkipButton(),
        // A karaoke video whose title does not say so: play it as it is.
        if (isYoutubeLink(widget.source))
          IconButton(
            tooltip: 'Phát video gốc',
            icon: const Icon(Icons.smart_display_rounded),
            onPressed: () => Navigator.of(context).pushReplacement(
              MaterialPageRoute<void>(
                builder: (_) =>
                    YoutubeVideoScreen(url: widget.source, title: widget.title),
              ),
            ),
          ),
      ],
      background: SongBackdrop(cover: cover),
      body: Stack(
        children: [
          Positioned.fill(
            child: song == null && !(live?.playable.value ?? false)
                ? processing(context)
                : Padding(
                    padding: const EdgeInsets.fromLTRB(16, 4, 16, 16),
                    child: Column(
                      children: [
                        GlassCard(
                          radius: 18,
                          padding: const EdgeInsets.fromLTRB(14, 2, 4, 2),
                          // As tall with or without buttons, so it does not jump
                          // when processing ends.
                          child: ConstrainedBox(
                            constraints: const BoxConstraints(minHeight: 48),
                            child: lyricsBar(context),
                          ),
                        ),
                        Expanded(
                          child: LayoutBuilder(
                            builder: (context, box) {
                              // The cover takes what the two lyric places leave,
                              // up to 200 tall; on short screens it is left out.
                              final room = box.maxHeight - _lyricsHeight;
                              final height = min(room - 24, 200.0);
                              return Column(
                                children: [
                                  if (height >= 96) ...[
                                    const SizedBox(height: 24),
                                    CoverThumbnail(
                                      cover: cover,
                                      height: height,
                                    ),
                                  ],
                                  Expanded(child: lyricsView(context)),
                                ],
                              );
                            },
                          ),
                        ),
                        controls(context),
                      ],
                    ),
                  ),
          ),
          if (nextUp)
            Positioned.fill(
              child: NextUpCard(onStay: () => setState(() => nextUp = false)),
            ),
        ],
      ),
    );
  }
}

/// A small round button with a caption, beside the play button.
class _RoundAction extends StatelessWidget {
  const _RoundAction({
    required this.hint,
    required this.label,
    required this.icon,
    required this.onTap,
  });

  final String hint;
  final String label;
  final IconData icon;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      label: hint,
      button: true,
      excludeSemantics: true,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          IconButton.outlined(
            onPressed: onTap,
            style: IconButton.styleFrom(
              side: const BorderSide(color: AppColors.edge),
              backgroundColor: AppColors.glass,
              fixedSize: const Size.square(48),
            ),
            icon: Icon(icon),
          ),
          const SizedBox(height: 4),
          Text(
            label,
            style: Theme.of(context).textTheme.labelSmall
                ?.copyWith(color: AppColors.muted),
          ),
        ],
      ),
    );
  }
}
