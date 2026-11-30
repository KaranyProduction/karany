import 'dart:async';
import 'dart:math';

import 'package:material_ui/material_ui.dart';
import 'package:just_audio/just_audio.dart';

import 'duet.dart';
import 'duet_screen.dart';
import 'karaoke_engine.dart';
import 'karaoke_line.dart';
import 'live_song.dart';
import 'lyrics_align.dart';
import 'lyrics_screen.dart';
import 'lyrics_search_sheet.dart';
import 'lyrics_store.dart';
import 'now_playing.dart';
import 'queue_screen.dart';
import 'song_backdrop.dart';
import 'synced_video.dart';
import 'ui/glass.dart';
import 'ui/theme.dart';
import 'youtube.dart' show isYoutubeLink;
import 'youtube_video_screen.dart';

/// Sings a song. The song itself lives in [NowPlaying]: leaving this screen
/// keeps it playing, and opening it again for the same song picks it up.
class KaraokeScreen extends StatefulWidget {
  const KaraokeScreen({
    super.key,
    required this.source,
    required this.title,
    this.artist = '',
    this.singer = '',
    this.autoplay = true,
    this.video = false,
    this.initialTone = 0,
  });
  final String source, title;

  /// A downloaded YouTube karaoke video, sung with its own lyrics.
  final bool video;

  /// The key to start in, for a video downloaded to change it.
  final int initialTone;

  /// Who sings it, from the queue.
  final String singer;

  /// The singer, when known, to search lyrics with.
  final String artist;

  /// Start playing as soon as the song can be sung. Opening the song that
  /// is already playing picks it up as it is instead.
  final bool autoplay;
  @override
  State<KaraokeScreen> createState() => _KaraokeState();
}

/// Height the two lyric places need: three 26 px lines each at 1.3 line
/// height, the gap between them and the countdown above, with some air.
const _lyricsHeight = 2 * 3 * 26 * 1.3 + 20 + 32 + 40;

class _KaraokeState extends State<KaraokeScreen> {
  final now = NowPlaying.instance;
  late KaraokeSession session;
  StreamSubscription<String>? messages;

  @override
  void initState() {
    super.initState();
    keepScreenOn(true);
    now.screenOpened();
    bind(
      now.open(
        source: widget.source,
        title: widget.title,
        artist: widget.artist,
        singer: widget.singer,
        autoplay: widget.autoplay,
        video: widget.video,
        initialTone: widget.initialTone,
      ),
    );
    now.addListener(onNowPlaying);
  }

  void bind(KaraokeSession next) {
    messages?.cancel();
    session = next;
    messages = next.messages.stream.listen(say);
  }

  /// Follows the queue: a new song shows here, a video opens its screen, and
  /// a closed session leaves.
  void onNowPlaying() {
    if (!mounted) return;
    // Only the screen on top follows; one being replaced or covered waits.
    final onTop = ModalRoute.of(context)?.isCurrent ?? false;
    final video = now.pendingVideo;
    if (!onTop && (video != null || now.session == null)) return;
    if (video != null) {
      now.takeVideo();
      Navigator.of(context).pushReplacement(
        MaterialPageRoute<void>(
          builder: (_) =>
              YoutubeVideoScreen(url: video.source, title: video.title),
        ),
      );
      return;
    }
    final current = now.session;
    if (current == null) {
      Navigator.of(context).pop();
      return;
    }
    setState(() {
      if (current != session) bind(current);
    });
  }

  @override
  void dispose() {
    now.removeListener(onNowPlaying);
    now.screenClosed();
    messages?.cancel();
    keepScreenOn(false);
    super.dispose();
  }

  void say(String message) =>
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(message)));

  Future<void> pickOnline() async {
    final s = session;
    final recognized = await recognizedLyrics(s.song!);
    if (!mounted) return;
    final picked = await pickLyricsOnline(
      context,
      s.searchTitle,
      s.player.duration,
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
    await s.useOnline(match);
  }

  /// Where the lyrics come from, with what the user can do about it.
  Widget lyricsBar(BuildContext context) {
    final s = session;
    final from = s.lyricsFrom;
    final style = Theme.of(context).textTheme.bodySmall;
    final (
      Widget icon,
      String label,
      List<Widget> actions,
    ) = switch (from?.kind) {
      _ when s.video => (
        const Icon(
          Icons.download_done_rounded,
          size: 18,
          color: AppColors.orange,
        ),
        'Video karaoke đã tải: lời trên hình, hát được offline',
        const <Widget>[],
      ),
      _ when s.early => (
        const SizedBox.square(
          dimension: 16,
          child: CircularProgressIndicator(strokeWidth: 2),
        ),
        s.status,
        const <Widget>[],
      ),
      _ when s.lookingUp => (
        const SizedBox.square(
          dimension: 16,
          child: CircularProgressIndicator(strokeWidth: 2),
        ),
        'Đang tìm lời bài hát trên mạng…',
        const <Widget>[],
      ),
      _ when s.preparingDuet => (
        const SizedBox.square(
          dimension: 16,
          child: CircularProgressIndicator(strokeWidth: 2),
        ),
        'Đang chuẩn bị song ca…',
        const <Widget>[],
      ),
      _ when s.duetMe != null => (
        const Icon(Icons.people_rounded, size: 18, color: AppColors.orange),
        'Song ca: bạn hát câu cam, ca sĩ hát câu xanh',
        [
          TextButton(
            style: _barButton,
            onPressed: editVoices,
            child: const Text('Gán giọng'),
          ),
        ],
      ),
      LyricsKind.online || LyricsKind.onlineSynced => (
        const Icon(Icons.cloud_done_rounded, size: 18, color: AppColors.orange),
        'Lời: ${from!.track} — ${from.artist}',
        [
          TextButton(
            style: _barButton,
            onPressed: pickOnline,
            child: const Text('Đổi'),
          ),
          TextButton(
            style: _barButton,
            onPressed: s.useRecognized,
            child: const Text('Bỏ'),
          ),
        ],
      ),
      LyricsKind.pasted => (
        const Icon(Icons.edit_note_rounded, size: 18, color: AppColors.orange),
        'Lời bạn đã dán',
        [
          TextButton(
            style: _barButton,
            onPressed: editLyrics,
            child: const Text('Sửa'),
          ),
        ],
      ),
      _ => (
        const Icon(Icons.graphic_eq_rounded, size: 18, color: AppColors.muted),
        'Lời nhận dạng tự động, có thể sai',
        [
          TextButton(
            style: _barButton,
            onPressed: pickOnline,
            child: const Text('Tìm lời'),
          ),
        ],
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

  /// What plays under the singing: the backing track, the separated vocal,
  /// or a duet with the original singer.
  Future<void> trackOptions() async {
    final s = session;
    final choice = await showGlassSheet<String>(
      context: context,
      builder: (context) {
        Widget option(
          String value,
          IconData icon,
          String title,
          String? subtitle,
          bool selected,
        ) => ListTile(
          leading: Icon(icon, color: selected ? AppColors.orange : null),
          title: Text(title),
          subtitle: subtitle == null ? null : Text(subtitle),
          trailing: selected
              ? const Icon(Icons.check_rounded, color: AppColors.orange)
              : null,
          onTap: () => Navigator.pop(context, value),
        );
        return Padding(
          padding: const EdgeInsets.fromLTRB(8, 0, 8, 16),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              option(
                'backing',
                Icons.music_note_rounded,
                'Nhạc nền',
                'Hát một mình',
                !s.vocal && s.duetMe == null,
              ),
              option(
                'vocal',
                Icons.record_voice_over_rounded,
                'Giọng đã tách',
                'Nghe lại giọng ca sĩ',
                s.vocal,
              ),
              const Divider(height: 16),
              option(
                'low',
                Icons.people_rounded,
                'Song ca: tôi hát giọng nam',
                'Ca sĩ nữ hát phần của họ',
                s.duetMe == Voice.low,
              ),
              option(
                'high',
                Icons.people_rounded,
                'Song ca: tôi hát giọng nữ',
                'Ca sĩ nam hát phần của họ',
                s.duetMe == Voice.high,
              ),
              option(
                'voices',
                Icons.tune_rounded,
                'Gán giọng từng câu',
                'Sửa câu nào của nam, của nữ',
                false,
              ),
            ],
          ),
        );
      },
    );
    if (choice == null || !mounted) return;
    switch (choice) {
      case 'backing':
        await s.playBacking();
      case 'vocal':
        if (!s.vocal) await s.changeStem();
      case 'voices':
        await editVoices();
      case final voice:
        final error = await s.singDuet(Voice.values.byName(voice));
        if (error != null && mounted) say(error);
    }
  }

  Future<void> editVoices() async {
    final message = await Navigator.of(context).push<String>(
      MaterialPageRoute(builder: (_) => VoiceEditorScreen(session: session)),
    );
    if (message != null && mounted) say(message);
  }

  /// Moving the lyrics earlier or later, and editing them.
  Future<void> lyricsOptions() async {
    final edit = await showGlassSheet<bool>(
      context: context,
      builder: (context) => _LyricsSheet(session: session),
    );
    if (edit == true && mounted) await editLyrics();
  }

  Future<void> editLyrics() async {
    final s = session;
    final dir = s.song!;
    final message = await Navigator.of(context).push<String>(
      MaterialPageRoute(
        builder: (_) => LyricsScreen(
          song: dir,
          source: s.source,
          title: s.searchTitle,
          length: s.player.duration,
        ),
      ),
    );
    if (message == null || !mounted) return;
    await s.reloadLyrics();
    if (mounted) say(message);
  }

  String clock(int ms) {
    final seconds = ms ~/ 1000;
    return '${seconds ~/ 60}:${(seconds % 60).toString().padLeft(2, '0')}';
  }

  Widget processing(BuildContext context) {
    final s = session;
    final text = Theme.of(context).textTheme;
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: GlassCard(
          padding: const EdgeInsets.all(28),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (s.error == null) ...[
                CoverThumbnail(cover: s.cover, height: 112),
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
                s.error ?? s.status,
                textAlign: TextAlign.center,
                style: text.titleMedium,
              ),
              const SizedBox(height: 20),
              if (s.error != null)
                FilledButton.icon(
                  onPressed: s.prepare,
                  icon: const Icon(Icons.refresh_rounded),
                  label: const Text('Thử lại'),
                )
              else if (s.job != null)
                OutlinedButton(
                  // Stops the song altogether; leaving with Back instead
                  // lets it process on.
                  onPressed: s.job!.isCancelled ? null : now.close,
                  child: const Text('Hủy'),
                ),
            ],
          ),
        ),
      ),
    );
  }

  Widget controls(BuildContext context) {
    final s = session;
    final player = s.player;
    // Its times update several times a second; the boundary keeps that
    // from repainting the rest of the screen.
    return RepaintBoundary(child: _controlsCard(context, s, player));
  }

  Widget _controlsCard(
    BuildContext context,
    KaraokeSession s,
    AudioPlayer player,
  ) {
    return GlassCard(
      strong: true,
      radius: 28,
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 16),
      child: StreamBuilder<Duration>(
        stream: player.positionStream,
        builder: (context, snapshot) {
          final ms = (snapshot.data ?? Duration.zero).inMilliseconds;
          final end = player.duration?.inMilliseconds ?? 0;
          final ready = s.early ? s.live!.readyMs.value : end;
          final reach = s.early ? max(0, ready - LiveSong.margin) : end;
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
                secondaryTrackValue: s.early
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
                    ToneControl(session: s),
                    Text(clock(end), style: small),
                  ],
                ),
              ),
              const SizedBox(height: 8),
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                children: [
                  if (!s.video)
                    _RoundAction(
                      hint: 'Chọn nhạc nền, giọng hoặc song ca',
                      label: s.duetMe != null
                          ? 'Song ca'
                          : s.vocal
                          ? 'Giọng'
                          : 'Beat',
                      icon: s.duetMe != null
                          ? Icons.people_rounded
                          : s.vocal
                          ? Icons.record_voice_over_rounded
                          : Icons.music_note_rounded,
                      onTap: s.switching || s.early || s.preparingDuet
                          ? null
                          : trackOptions,
                    ),
                  PlayButton(session: s, size: 68),
                  if (!s.video)
                    _RoundAction(
                      hint: 'Chỉnh hoặc sửa lời',
                      label: 'Lời',
                      icon: Icons.lyrics_rounded,
                      onTap: lyricsOptions,
                    ),
                ],
              ),
            ],
          );
        },
      ),
    );
  }

  /// The lyrics, [fontSize] large (they shrink to fit long lines).
  Widget lyricsView(BuildContext context, {double fontSize = 26}) =>
      // Lyrics fill in every frame; only they should repaint for it.
      RepaintBoundary(child: _lyricsView(context, fontSize));

  Widget _lyricsView(BuildContext context, double fontSize) {
    if (session.early) {
      // Lines appear as they are recognized, in the words of the online
      // lyrics once those fit.
      return ValueListenableBuilder<List<TimedText>>(
        valueListenable: session.earlyLyrics,
        builder: (context, lines, _) => lyricsOf(context, lines, fontSize),
      );
    }
    return lyricsOf(context, session.lyrics, fontSize);
  }

  Widget lyricsOf(
    BuildContext context,
    List<TimedText> lyrics,
    double fontSize,
  ) {
    final player = session.player;
    final style = Theme.of(context).textTheme.headlineSmall?.copyWith(
      fontSize: fontSize,
      fontWeight: FontWeight.w700,
      height: 1.3,
    );
    if (lyrics.isEmpty) {
      return Center(
        child: Text(
          session.early ? 'Đang nhận diện lời…' : 'Chưa nhận diện được lời',
          style: style?.copyWith(color: AppColors.muted),
        ),
      );
    }
    return StreamBuilder<Duration>(
      stream: player.positionStream,
      builder: (context, snapshot) {
        final ms =
            (snapshot.data ?? Duration.zero).inMilliseconds +
            session.lyricsOffsetMs;
        final skip = skipTarget(lyrics, ms);
        return Stack(
          children: [
            Positioned.fill(
              // Leaves room for the skip button while it shows, so it does
              // not cover a line that wraps.
              child: AnimatedPadding(
                duration: const Duration(milliseconds: 250),
                curve: Curves.easeOut,
                padding: EdgeInsets.fromLTRB(8, 0, 8, skip == null ? 0 : 60),
                child: KaraokeLyrics(
                  lyrics: lyrics,
                  ms: ms,
                  position: () => session.lyricsPosition,
                  style: style ?? TextStyle(fontSize: fontSize),
                  // In a duet, the other singer's lines fill in blue.
                  sungColor: session.duetMe == null
                      ? null
                      : (line) {
                          final voice = session.voiceOf(line);
                          return voice == session.duetMe || voice == Voice.both
                              ? AppColors.orange
                              : AppColors.partner;
                        },
                ),
              ),
            ),
            Positioned(
              left: 0,
              right: 0,
              bottom: 8,
              child: Center(
                child: AnimatedSwitcher(
                  duration: const Duration(milliseconds: 250),
                  child: skip == null
                      ? const SizedBox.shrink()
                      : _SkipBreakButton(
                          key: ValueKey(skip.target),
                          intro: skip.intro,
                          onPressed: () => skipBreak(skip.target),
                        ),
                ),
              ),
            ),
          ],
        );
      },
    );
  }

  /// Jumps to [lyricsMs] in lyrics time, within what is processed.
  void skipBreak(int lyricsMs) {
    final s = session;
    var to = lyricsMs - s.lyricsOffsetMs;
    final live = s.live;
    if (s.early && live != null) {
      to = min(to, live.readyMs.value - LiveSong.margin);
    }
    if (to > s.player.position.inMilliseconds) {
      s.player.seek(Duration(milliseconds: to));
    }
  }

  /// Where the lyrics come from, as a card.
  Widget lyricsCard(BuildContext context) => GlassCard(
    radius: 18,
    padding: const EdgeInsets.fromLTRB(14, 2, 4, 2),
    // As tall with or without buttons, so it does not jump when processing
    // ends.
    child: ConstrainedBox(
      constraints: const BoxConstraints(minHeight: 48),
      child: lyricsBar(context),
    ),
  );

  /// Upright phones: the lyrics card, cover and lyrics, then the controls.
  /// The downloaded karaoke video, following the sound.
  Widget videoView() {
    final file = session.videoFile;
    if (file == null) return const SizedBox.shrink();
    return RepaintBoundary(
      child: ClipRRect(
        borderRadius: BorderRadius.circular(18),
        child: SyncedVideo(file: file, player: session.player),
      ),
    );
  }

  Widget stacked(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 4, 16, 16),
      child: Column(
        children: [
          lyricsCard(context),
          Expanded(
            child: session.video
                ? Center(child: videoView())
                : LayoutBuilder(
                    builder: (context, box) {
                      // The cover takes what the two lyric places leave, up to
                      // 200 tall; on short screens it is left out.
                      final room = box.maxHeight - _lyricsHeight;
                      final height = min(room - 24, 200.0);
                      return Column(
                        children: [
                          if (height >= 96) ...[
                            const SizedBox(height: 24),
                            CoverThumbnail(
                              cover: session.cover,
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
    );
  }

  /// Sideways phones and tablets: cover and controls on the left, the
  /// lyrics large on the right, as karaoke screens show them.
  Widget sideBySide(BuildContext context, BoxConstraints box) {
    final panel = min(440.0, box.maxWidth * 0.4);
    // Two places of three lines each, with the countdown and gaps, fill the
    // height; the font follows, from phone to TV-like tablets.
    final font = ((box.maxHeight - 120) / 7.8).clamp(22.0, 48.0);
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 4, 16, 16),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          SizedBox(
            width: panel,
            child: Column(
              children: [
                lyricsCard(context),
                Expanded(
                  child: LayoutBuilder(
                    builder: (context, area) {
                      final height = min(
                        area.maxHeight - 32,
                        session.cover.wide ? (panel - 16) * 9 / 16 : panel - 48,
                      );
                      return height >= 72
                          ? Center(
                              child: CoverThumbnail(
                                cover: session.cover,
                                height: height,
                              ),
                            )
                          : const SizedBox.shrink();
                    },
                  ),
                ),
                controls(context),
              ],
            ),
          ),
          const SizedBox(width: 24),
          Expanded(
            child: session.video
                ? Center(child: videoView())
                : lyricsView(context, fontSize: font),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final s = session;
    final countdown = now.countdown;
    return GlassScaffold(
      showBottomBar: false,
      // Uses the whole screen, sideways too.
      maxWidth: null,
      title: Text(s.title, maxLines: 1, overflow: TextOverflow.ellipsis),
      actions: [
        SkipButton(onSkip: now.advance),
        // A karaoke video whose title does not say so: play it as it is.
        if (isYoutubeLink(s.source) && !s.video)
          IconButton(
            tooltip: 'Phát video gốc',
            icon: const Icon(Icons.smart_display_rounded),
            // The video screen stops this song when it opens.
            onPressed: () {
              final source = s.source, title = s.title;
              Navigator.of(context).pushReplacement(
                MaterialPageRoute<void>(
                  builder: (_) => YoutubeVideoScreen(url: source, title: title),
                ),
              );
            },
          ),
      ],
      background: SongBackdrop(cover: s.cover),
      body: Stack(
        children: [
          Positioned.fill(
            child: !s.playable
                ? processing(context)
                : LayoutBuilder(
                    builder: (context, box) =>
                        box.maxWidth > box.maxHeight * 1.15 &&
                            box.maxWidth >= 600
                        ? sideBySide(context, box)
                        : stacked(context),
                  ),
          ),
          if (countdown != null)
            Positioned.fill(
              child: NextUpCard(
                seconds: countdown,
                onStay: now.stay,
                onGo: now.advance,
              ),
            ),
        ],
      ),
    );
  }
}

/// [ms] as seconds the Vietnamese way, without a sign: "0,25", "1,5", "2".
String formatSeconds(int ms) {
  final text = (ms.abs() / 1000).toStringAsFixed(2);
  return text.replaceFirst(RegExp(r'\.?0+$'), '').replaceAll('.', ',');
}

/// Skips the intro or a long instrumental break, as karaoke machines do.
class _SkipBreakButton extends StatelessWidget {
  const _SkipBreakButton({
    super.key,
    required this.intro,
    required this.onPressed,
  });

  final bool intro;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    return FilledButton.tonalIcon(
      style: FilledButton.styleFrom(
        backgroundColor: AppColors.glassStrong,
        foregroundColor: AppColors.text,
        side: const BorderSide(color: AppColors.edge),
      ),
      onPressed: onPressed,
      icon: const Icon(Icons.fast_forward_rounded, color: AppColors.orange),
      label: Text(intro ? 'Bỏ qua dạo đầu' : 'Bỏ qua nhạc dạo'),
    );
  }
}

/// Moves the lyrics earlier or later a quarter second at a time, and leads
/// to editing them.
class _LyricsSheet extends StatelessWidget {
  const _LyricsSheet({required this.session});

  final KaraokeSession session;

  static String _seconds(int ms) => formatSeconds(ms);

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    return ListenableBuilder(
      listenable: session,
      builder: (context, _) {
        final offset = session.lyricsOffsetMs;
        final step = KaraokeSession.offsetStepMs;
        final label = offset == 0
            ? 'Lời đang hiện đúng như căn tự động'
            : offset > 0
            ? 'Lời hiện sớm hơn ${_seconds(offset)} giây'
            : 'Lời hiện muộn hơn ${_seconds(offset)} giây';
        return Padding(
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                'Lời bị lệch?',
                textAlign: TextAlign.center,
                style: text.titleMedium?.copyWith(fontWeight: FontWeight.w600),
              ),
              const SizedBox(height: 4),
              Text(
                label,
                textAlign: TextAlign.center,
                style: text.bodyMedium?.copyWith(
                  color: offset == 0 ? AppColors.muted : AppColors.orange,
                ),
              ),
              const SizedBox(height: 12),
              Row(
                children: [
                  Expanded(
                    child: OutlinedButton.icon(
                      onPressed: offset <= -KaraokeSession.maxOffsetMs
                          ? null
                          : () => session.setLyricsOffset(offset - step),
                      icon: const Icon(Icons.fast_rewind_rounded),
                      label: const Text('Hiện muộn hơn'),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: OutlinedButton.icon(
                      onPressed: offset >= KaraokeSession.maxOffsetMs
                          ? null
                          : () => session.setLyricsOffset(offset + step),
                      icon: const Icon(Icons.fast_forward_rounded),
                      label: const Text('Hiện sớm hơn'),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 14),
              Text(
                'Mỗi lần bấm 0,25 giây. Chữ chạy sau giọng hát thì bấm "Hiện '
                'sớm hơn". App nhớ cho lần hát sau.',
                textAlign: TextAlign.center,
                style: text.bodySmall?.copyWith(color: AppColors.muted),
              ),
              const SizedBox(height: 6),
              if (offset != 0)
                TextButton(
                  onPressed: () => session.setLyricsOffset(0),
                  child: const Text('Về như căn tự động'),
                ),
              const Divider(height: 24),
              ListTile(
                leading: const Icon(Icons.edit_note_rounded),
                title: const Text('Sửa hoặc dán lời'),
                subtitle: session.early
                    ? const Text('Được sau khi xử lý xong bài')
                    : null,
                enabled: !session.early,
                onTap: () => Navigator.pop(context, true),
              ),
            ],
          ),
        );
      },
    );
  }
}

/// Lowers or raises the key a semitone at a time, between the times under
/// the slider: as on karaoke machines, for a woman singing a man's song or
/// the other way round.
class ToneControl extends StatelessWidget {
  const ToneControl({super.key, required this.session});

  final KaraokeSession session;

  @override
  Widget build(BuildContext context) {
    final tone = session.tone;
    final label = tone == 0 ? 'Tone gốc' : 'Tone ${tone > 0 ? '+' : ''}$tone';
    Widget step(IconData icon, String hint, int by, bool enabled) => IconButton(
      tooltip: hint,
      visualDensity: VisualDensity.compact,
      iconSize: 20,
      icon: Icon(icon),
      onPressed: enabled ? () => session.setTone(tone + by) : null,
    );
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        step(
          Icons.remove_rounded,
          'Hạ tone',
          -1,
          tone > KaraokeSession.minTone,
        ),
        GestureDetector(
          // A tap on the label goes back to the original key.
          onTap: tone == 0 ? null : () => session.setTone(0),
          child: SizedBox(
            width: 76,
            child: Text(
              label,
              textAlign: TextAlign.center,
              style: TextStyle(
                fontWeight: FontWeight.w600,
                color: tone == 0 ? AppColors.muted : AppColors.orange,
              ),
            ),
          ),
        ),
        step(Icons.add_rounded, 'Tăng tone', 1, tone < KaraokeSession.maxTone),
      ],
    );
  }
}

/// Play/pause for a session, with a spinner while it waits for processing.
class PlayButton extends StatelessWidget {
  const PlayButton({super.key, required this.session, required this.size});

  final KaraokeSession session;
  final double size;

  @override
  Widget build(BuildContext context) {
    final player = session.player;
    return StreamBuilder<PlayerState>(
      stream: player.playerStateStream,
      builder: (context, state) {
        final done = state.data?.processingState == ProcessingState.completed;
        final playing = player.playing && !done;
        // Caught up with processing, or loading.
        final waiting =
            playing &&
            (state.data?.processingState == ProcessingState.buffering ||
                state.data?.processingState == ProcessingState.loading);
        return Semantics(
          label: playing ? 'Tạm dừng' : 'Phát',
          button: true,
          excludeSemantics: true,
          child: SizedBox.square(
            dimension: size,
            child: FilledButton(
              style: FilledButton.styleFrom(
                shape: const CircleBorder(),
                padding: EdgeInsets.zero,
              ),
              onPressed: session.switching || !session.playable
                  ? null
                  : session.togglePlay,
              child: waiting
                  ? SizedBox.square(
                      dimension: size * 0.4,
                      child: const CircularProgressIndicator(
                        strokeWidth: 3,
                        color: AppColors.onOrange,
                      ),
                    )
                  : Icon(
                      playing ? Icons.pause_rounded : Icons.play_arrow_rounded,
                      size: size * 0.53,
                    ),
            ),
          ),
        );
      },
    );
  }
}

/// The buttons in the lyrics source bar: close together, as one group.
final _barButton = TextButton.styleFrom(
  padding: const EdgeInsets.symmetric(horizontal: 10),
  minimumSize: const Size(0, 40),
  tapTargetSize: MaterialTapTargetSize.shrinkWrap,
  visualDensity: VisualDensity.compact,
);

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
