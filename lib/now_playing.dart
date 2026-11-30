import 'dart:async';
import 'dart:io';
import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:flutter/scheduler.dart';
import 'package:just_audio/just_audio.dart';

import 'cancel.dart';
import 'live_song.dart';
import 'lyrics_align.dart';
import 'lyrics_search.dart';
import 'lyrics_store.dart';
import 'song_backdrop.dart';
import 'song_queue.dart';

/// One song being sung: its processing, player, lyrics and cover. It lives
/// in [NowPlaying], not in a screen, so the song keeps playing (and
/// processing) while the user browses for the next one.
class KaraokeSession extends ChangeNotifier {
  KaraokeSession({
    required this.source,
    required this.title,
    this.artist = '',
    this.singer = '',
    this.autoplay = false,
  }) : cover = SongCover(source) {
    _ended = player.processingStateStream.listen((state) {
      if (state == ProcessingState.completed) NowPlaying.instance._songEnded();
    });
    prepare();
  }

  final String source, title;

  /// The singer, when known, to search lyrics with.
  final String artist;

  /// Who sings it, when the queue said; empty otherwise.
  final String singer;

  /// Start playing as soon as the song can be sung, as queued songs do.
  final bool autoplay;

  final player = AudioPlayer();
  final SongCover cover;
  String status = 'Đang chuẩn bị…';
  String? error;
  Directory? song;
  List<TimedText> lyrics = [];
  bool vocal = false, switching = false, lookingUp = false;
  CancelToken? job;
  LyricsSource? lyricsFrom;

  /// The song while it is still processed, sung from what is ready. It stays
  /// the player's source after processing until the stems are switched.
  LiveSong? live;

  /// Key change in semitones, from [minTone] to [maxTone]: lower for a
  /// man singing a woman's song and the other way round.
  int tone = 0;
  static const minTone = -6, maxTone = 6;

  /// How much earlier than recorded the lyrics show, in ms; negative shows
  /// them later. For lyrics that are aligned a little off.
  int lyricsOffsetMs = 0;
  static const offsetStepMs = 250, maxOffsetMs = 10000;

  /// Where the lyrics are at: the playback position moved by
  /// [lyricsOffsetMs].
  Duration get lyricsPosition =>
      player.position + Duration(milliseconds: lyricsOffsetMs);

  /// Changes the key by [semitones] without changing the tempo, and
  /// remembers it for this song.
  Future<void> setTone(int semitones) async {
    tone = semitones.clamp(minTone, maxTone);
    _changed();
    await player.setPitch(pow(2, tone / 12).toDouble());
    await _save(_toneFile, tone);
  }

  /// Shows the lyrics [ms] earlier (later when negative), remembered for
  /// this song.
  Future<void> setLyricsOffset(int ms) async {
    lyricsOffsetMs = ms.clamp(-maxOffsetMs, maxOffsetMs);
    _changed();
    await _save(_offsetFile, lyricsOffsetMs);
  }

  static const _toneFile = 'tone.txt', _offsetFile = 'lyrics_offset.txt';

  /// Stores a per-song setting, once the song's folder exists.
  Future<void> _save(String name, int value) async {
    final dir = song;
    if (dir == null) return;
    try {
      await File('${dir.path}/$name').writeAsString('$value');
    } on Object {
      // Only forgets the setting next time.
    }
  }

  Future<int?> _load(Directory dir, String name) async {
    try {
      return int.parse((await File('${dir.path}/$name').readAsString()).trim());
    } on Object {
      return null;
    }
  }

  /// The key and lyrics offset this song was last sung with, once its
  /// folder is known. Ones chosen while processing win, and are stored now.
  Future<void> _restoreSettings(Directory dir) async {
    final savedTone = await _load(dir, _toneFile);
    await setTone(tone == 0 ? savedTone ?? 0 : tone);
    final savedOffset = await _load(dir, _offsetFile);
    await setLyricsOffset(
      lyricsOffsetMs == 0 ? savedOffset ?? 0 : lyricsOffsetMs,
    );
  }

  /// Things to tell the user, shown by the karaoke screen if it is open.
  final messages = StreamController<String>.broadcast();

  StreamSubscription<ProcessingState>? _ended;
  bool _started = false;
  bool _disposed = false;

  /// Whether the song is being sung before processing finished.
  bool get early => song == null && live != null;

  /// Whether there is something to play.
  bool get playable => song != null || (live?.playable.value ?? false);

  /// What to search lyrics online with: "Title - Artist" when the artist is
  /// known, which lyricsQueries() also tries part by part.
  String get searchTitle => artist.isEmpty ? title : '$title - $artist';

  void _changed() {
    if (!_disposed) notifyListeners();
  }

  void _say(String message) {
    if (!_disposed) messages.add(message);
  }

  void _onLiveChanged() {
    _changed();
    if (live?.playable.value ?? false) _startOnce();
  }

  /// Plays once, for [autoplay].
  void _startOnce() {
    if (!autoplay || _started || _disposed) return;
    _started = true;
    player.play();
  }

  void _closeLive() {
    final current = live;
    if (current == null) return;
    live = null;
    current.playable.removeListener(_onLiveChanged);
    player.stop();
    current.dispose();
  }

  Future<void> prepare() async {
    _closeLive();
    final queue = SongQueue.instance;
    queue.foregroundStarted(source);
    // The queue may already be preparing this song: take that over.
    final current = queue.adopt(source) ?? SongJob(source, title);
    final token = current.cancel;
    void showStatus() {
      if (!token.isCancelled) {
        status = current.status.value;
        _changed();
      }
    }

    void takeLive() {
      final song = current.live.value;
      if (song == null || live == song || current.finished) return;
      if (_disposed || token.isCancelled) return;
      current.adopted = true;
      song.playable.addListener(_onLiveChanged);
      live = song;
      _changed();
      player.setAudioSource(song.source).ignore();
    }

    current.adopted = true;
    current.status.addListener(showStatus);
    current.live.addListener(takeLive);
    error = null;
    job = token;
    status = current.status.value;
    _changed();
    takeLive();
    try {
      final dir = await current.done;
      if (_disposed) return;
      final lines = await readLyrics(dir);
      final from = await lyricsSource(dir);
      if (_disposed) return;
      // A live song keeps playing; it already holds the whole backing track.
      if (live == null) await player.setFilePath('${dir.path}/music.m4a');
      _startOnce();
      song = dir;
      lyrics = lines;
      lyricsFrom = from;
      _changed();
      cover.attach(dir);
      _restoreSettings(dir);
      // Recognized lyrics are often wrong; look for the real ones once.
      if (from == null) lookUpLyrics();
    } catch (e) {
      if (!_disposed) {
        _closeLive();
        error = e is StateError ? e.message : e.toString();
        _changed();
      }
    } finally {
      current.status.removeListener(showStatus);
      current.live.removeListener(takeLive);
      queue.foregroundFinished();
      job = null;
      _changed();
    }
  }

  /// Stops processing.
  void cancel() {
    job?.cancel();
    status = 'Đang dừng…';
    _changed();
  }

  Future<void> reloadLyrics() async {
    final lines = await readLyrics(song!);
    final from = await lyricsSource(song!);
    if (_disposed) return;
    lyrics = lines;
    lyricsFrom = from;
    _changed();
  }

  static String describe(LyricsChoice choice) =>
      'Đã dùng lời "${choice.match.track}" của ${choice.match.artist}'
      '${choice.synced ? ' với mốc thời gian có sẵn' : ''}.';

  Future<void> lookUpLyrics() async {
    lookingUp = true;
    _changed();
    try {
      final choice = await findLyricsOnline(
        song!,
        searchTitle,
        player.duration,
      );
      await reloadLyrics();
      if (choice != null) _say(describe(choice));
    } on Object {
      // Offline or LRCLIB unreachable: keep recognized lyrics, retry later.
    } finally {
      lookingUp = false;
      _changed();
    }
  }

  /// Uses lyrics the user picked online.
  Future<void> useOnline(LyricsMatch match) async {
    lookingUp = true;
    _changed();
    try {
      final choice = await useLyrics(song!, match, player.duration);
      await reloadLyrics();
      _say(describe(choice));
    } finally {
      lookingUp = false;
      _changed();
    }
  }

  Future<void> useRecognized() async {
    await restoreRecognized(song!);
    await reloadLyrics();
    _say('Đang dùng lời nhận dạng tự động.');
  }

  /// Switches between the backing track and the separated vocal.
  Future<void> changeStem() async {
    final position = player.position;
    final playing = player.playing;
    switching = true;
    _changed();
    try {
      await player.pause();
      await player.setFilePath(
        '${song!.path}/${vocal ? 'music' : 'vocals'}.m4a',
        initialPosition: position,
      );
      if (_disposed) return;
      // The player now reads the stored tracks.
      live?.playable.removeListener(_onLiveChanged);
      live?.dispose();
      live = null;
      vocal = !vocal;
      if (playing) player.play();
    } finally {
      switching = false;
      _changed();
    }
  }

  Future<void> togglePlay() async {
    if (player.processingState == ProcessingState.completed) {
      await player.seek(Duration.zero);
      await player.play();
    } else if (player.playing) {
      await player.pause();
    } else {
      await player.play();
    }
  }

  @override
  void dispose() {
    _disposed = true;
    // Ending the session stops processing; the next song would wait for it.
    job?.cancel();
    _ended?.cancel();
    player.dispose();
    live?.dispose();
    cover.dispose();
    messages.close();
    super.dispose();
  }
}

/// The song being sung, kept across screens, and moving on through the
/// queue when it ends, whichever screen is open.
class NowPlaying extends ChangeNotifier {
  NowPlaying._();

  static final instance = NowPlaying._();

  KaraokeSession? get session => _session;
  KaraokeSession? _session;

  /// Seconds before the next queued song starts; null when not counting.
  int? get countdown => _countdown;
  int? _countdown;
  Timer? _timer;

  /// A karaoke video came up next in the queue; it plays in its own screen,
  /// which the karaoke screen or the now-playing bar opens.
  QueueItem? pendingVideo;

  /// Karaoke screens open; the now-playing bar hides while one is.
  int get screens => _screens;
  int _screens = 0;

  /// Seconds the next-up countdown lasts.
  static const nextUpSeconds = 5;

  bool _notifyScheduled = false;

  /// Screens open and start songs while Flutter builds them; listeners in
  /// other screens must not rebuild in the middle of that, so the news
  /// waits for the frame to finish.
  @override
  void notifyListeners() {
    final phase = SchedulerBinding.instance.schedulerPhase;
    if (phase != SchedulerPhase.persistentCallbacks) {
      super.notifyListeners();
      return;
    }
    if (_notifyScheduled) return;
    _notifyScheduled = true;
    SchedulerBinding.instance.addPostFrameCallback((_) {
      _notifyScheduled = false;
      super.notifyListeners();
    });
  }

  void screenOpened() {
    _screens++;
    notifyListeners();
  }

  void screenClosed() {
    _screens--;
    notifyListeners();
  }

  /// The session for [source]: the current one if it is that song, else a
  /// new one replacing it.
  KaraokeSession open({
    required String source,
    required String title,
    String artist = '',
    String singer = '',
    bool autoplay = false,
  }) {
    final current = _session;
    if (current != null && current.source == source && current.error == null) {
      return current;
    }
    _stopCountdown();
    pendingVideo = null;
    current?.removeListener(notifyListeners);
    current?.dispose();
    final session = KaraokeSession(
      source: source,
      title: title,
      artist: artist,
      singer: singer,
      autoplay: autoplay,
    )..addListener(notifyListeners);
    _session = session;
    notifyListeners();
    return session;
  }

  /// Stops and forgets the current song.
  void close() {
    _stopCountdown();
    pendingVideo = null;
    final current = _session;
    _session = null;
    current?.removeListener(notifyListeners);
    current?.dispose();
    notifyListeners();
  }

  void _songEnded() {
    if (SongQueue.instance.next == null) return;
    _countdown = nextUpSeconds;
    _timer?.cancel();
    _timer = Timer.periodic(const Duration(seconds: 1), (_) {
      final left = (_countdown ?? 1) - 1;
      if (left <= 0) {
        advance();
      } else {
        _countdown = left;
        notifyListeners();
      }
    });
    notifyListeners();
  }

  void _stopCountdown() {
    _timer?.cancel();
    _timer = null;
    _countdown = null;
  }

  /// Stays on the ended song instead of moving on.
  void stay() {
    _stopCountdown();
    notifyListeners();
  }

  /// Sings the next queued song. A karaoke song starts here; a video is left
  /// in [pendingVideo] for a screen to open.
  void advance() {
    _stopCountdown();
    final item = SongQueue.instance.takeNext();
    if (item == null) {
      notifyListeners();
      return;
    }
    if (item.kind == QueueKind.karaoke) {
      open(
        source: item.source,
        title: item.title,
        artist: item.artist,
        singer: item.singer,
        autoplay: true,
      );
    } else {
      // Set before the song goes, so screens see a video coming rather
      // than nothing left to play.
      pendingVideo = item;
      final current = _session;
      _session = null;
      current?.removeListener(notifyListeners);
      current?.dispose();
      notifyListeners();
    }
  }

  /// Takes the pending video to open it.
  QueueItem? takeVideo() {
    final item = pendingVideo;
    pendingVideo = null;
    if (item != null) notifyListeners();
    return item;
  }
}
