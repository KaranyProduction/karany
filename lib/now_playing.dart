import 'dart:async';
import 'dart:io';
import 'dart:isolate';
import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:flutter/scheduler.dart';
import 'package:just_audio/just_audio.dart';

import 'cancel.dart';
import 'duet.dart';
import 'karaoke_engine.dart' show prepareKaraokeVideo, songFile;
import 'live_song.dart';
import 'lyrics_align.dart';
import 'lyrics_search.dart';
import 'lyrics_store.dart';
import 'song_backdrop.dart';
import 'song_queue.dart';

/// [chooseEarlyLyrics] in an isolate. Top-level so the closure sent there
/// holds only its arguments, not a session.
Future<LyricsChoice?> _earlyLyricsOf(
  List<TimedText> heard,
  List<LyricsMatch> matches,
) => Isolate.run(() => chooseEarlyLyrics(heard, matches));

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
    this.video = false,
    this.initialTone = 0,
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

  /// A YouTube karaoke video sung offline with its own lyrics on screen:
  /// downloaded picture and sound, nothing separated or recognized.
  final bool video;

  /// The key to start in, as when changing it is what asked for the
  /// download.
  final int initialTone;

  /// The downloaded picture, for [video] sessions once ready.
  File? videoFile;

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

  /// The lines shown while the song is processed: online lyrics aligned to
  /// what was recognized so far once they clearly fit ([earlyChoice]),
  /// else the recognized lines themselves.
  final earlyLyrics = ValueNotifier<List<TimedText>>(const []);

  /// The online lyrics behind [earlyLyrics], if any.
  LyricsChoice? earlyChoice;

  /// Online results for this song, searched as soon as processing starts so
  /// real lyrics can replace recognized ones while it goes on.
  Future<List<LyricsMatch>>? _online;
  bool _matching = false, _matchAgain = false;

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

  /// New lines recognized: shows them, or the online lyrics they match.
  void _onLiveLines() {
    // Recognized lines are often wrong: they show only once no online
    // lyrics are coming, or they would show and run for the moment it
    // takes the real ones to fit.
    if (earlyChoice == null && _showRecognized) {
      earlyLyrics.value = live?.lines.value ?? const [];
    }
    _matchEarly();
  }

  /// Whether no online lyrics are coming while processing, so recognized
  /// lines show: none found, offline, or none fit once plenty was heard.
  bool _showRecognized = false;

  void _giveUpOnline() {
    if (_showRecognized) return;
    _showRecognized = true;
    if (earlyChoice == null) {
      earlyLyrics.value = live?.lines.value ?? const [];
    }
  }

  /// Aligns the online results to the lines recognized so far, off the UI
  /// thread, one run at a time. Once some fit, only those are aligned again.
  Future<void> _matchEarly() async {
    final online = _online;
    if (online == null) return;
    if (_matching) {
      _matchAgain = true;
      return;
    }
    _matching = true;
    try {
      do {
        _matchAgain = false;
        final List<LyricsMatch> matches;
        try {
          matches = await online;
        } on Object {
          return _giveUpOnline(); // Offline or LRCLIB too slow.
        }
        if (matches.isEmpty) return _giveUpOnline();
        final heard = live?.lines.value ?? const <TimedText>[];
        if (heard.isEmpty) return;
        final chosen = earlyChoice;
        final choice = await _earlyLyricsOf(
          heard,
          chosen == null ? matches : [chosen.match],
        );
        if (_disposed || live == null || song != null) return;
        if (choice != null) {
          earlyChoice = choice;
          earlyLyrics.value = choice.lines;
          _changed();
        } else if (chosen == null &&
            heard.fold(0, (n, l) => n + syllables(l.text).length) >=
                earlyLyricsGiveUp) {
          // Plenty heard and nothing fits: these are not the lyrics.
          _giveUpOnline();
        }
      } while (_matchAgain);
    } finally {
      _matching = false;
    }
  }

  void _closeLive() {
    final current = live;
    if (current == null) return;
    live = null;
    current.lines.removeListener(_onLiveLines);
    current.playable.removeListener(_onLiveChanged);
    player.stop();
    current.dispose();
  }

  Future<void> prepare() async {
    if (video) return _prepareVideo();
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
      song.lines.addListener(_onLiveLines);
      live = song;
      // Real lyrics can replace recognized ones while processing goes on.
      _online ??= searchAllLyrics(
        searchTitle,
      ).timeout(const Duration(seconds: 10))..ignore();
      _onLiveLines();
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
      // Online lyrics matched while processing stay up while the final
      // choice is made, rather than flashing back to recognized ones.
      final early = earlyChoice;
      lyrics = from == null && early != null ? early.lines : lines;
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

  Future<void> _prepareVideo() async {
    final token = CancelToken();
    error = null;
    job = token;
    status = 'Đang tải video karaoke…';
    _changed();
    try {
      final dir = await prepareKaraokeVideo(source, title, (text) {
        if (!token.isCancelled) {
          status = text;
          _changed();
        }
      }, cancel: token);
      if (_disposed) return;
      final audio = await songFile(dir, 'audio');
      final picture = await songFile(dir, 'video');
      if (audio == null || picture == null) {
        throw StateError(
          'Bản tải về bị thiếu, hãy xoá trong Bộ nhớ rồi tải lại.',
        );
      }
      await player.setFilePath(audio.path);
      if (_disposed) return;
      videoFile = picture;
      song = dir;
      _changed();
      cover.attach(dir);
      await _restoreSettings(dir);
      if (initialTone != 0 && tone == 0) await setTone(initialTone);
      _startOnce();
    } catch (e) {
      if (!_disposed) {
        error = e is StateError ? e.message : e.toString();
        _changed();
      }
    } finally {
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
    // New lines: work out their voices and mute the right parts again.
    final me = duetMe;
    if (me != null) singDuet(me).ignore();
  }

  static String describe(LyricsChoice choice) =>
      'Đã dùng lời "${choice.match.track}" của ${choice.match.artist}'
      '${choice.synced ? ' với mốc thời gian có sẵn' : ''}.';

  Future<void> lookUpLyrics() async {
    lookingUp = true;
    _changed();
    try {
      final online = _online;
      final choice = await findLyricsOnline(
        song!,
        searchTitle,
        player.duration,
        // The results searched while processing, if that search worked.
        search: online == null
            ? searchAllLyrics
            : (title) => online.catchError((_) => searchAllLyrics(title)),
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

  /// Plays [path] from where the current track is, as it was playing.
  Future<void> _switchTo(String path) async {
    final position = player.position;
    final playing = player.playing;
    switching = true;
    _changed();
    try {
      await player.pause();
      await player.setFilePath(path, initialPosition: position);
      if (_disposed) return;
      // The player now reads the stored tracks.
      live?.lines.removeListener(_onLiveLines);
      live?.playable.removeListener(_onLiveChanged);
      live?.dispose();
      live = null;
      if (playing) player.play();
    } finally {
      switching = false;
      _changed();
    }
  }

  /// Switches between the backing track and the separated vocal.
  Future<void> changeStem() async {
    final next = !vocal || duetMe != null ? 'vocals' : 'music';
    await _switchTo('${song!.path}/$next.m4a');
    vocal = next == 'vocals';
    duetMe = null;
    _changed();
  }

  /// Plays the backing track alone, the usual karaoke.
  Future<void> playBacking() async {
    if (!vocal && duetMe == null) return;
    await _switchTo('${song!.path}/music.m4a');
    vocal = false;
    duetMe = null;
    _changed();
  }

  /// In a duet, the voice the user sings; the original singer's vocal
  /// plays on the other lines. Null when not singing a duet.
  Voice? duetMe;

  /// Who sings each line, by line start, once known.
  Map<int, Voice>? voices;

  /// Working out voices or building the duet mix.
  bool preparingDuet = false;

  Voice voiceOf(TimedText line) => voices?[line.start] ?? Voice.both;

  /// Loads the voices set for this song, guessing those of lines without
  /// one. Returns false when the song does not sound like a duet and no
  /// voices were set by hand.
  Future<bool> _ensureVoices() async {
    final dir = song!;
    final saved = await loadVoices(dir);
    final missing = [
      for (final l in lyrics)
        if (!saved.containsKey(l.start)) l,
    ];
    if (missing.isNotEmpty) {
      final guessed = await detectVoices(dir, lyrics);
      if (guessed == null && saved.isEmpty) return false;
      for (var i = 0; i < lyrics.length; i++) {
        saved.putIfAbsent(lyrics[i].start, () => guessed?[i] ?? Voice.both);
      }
      await saveVoices(dir, saved);
    }
    voices = saved;
    return true;
  }

  /// Sings [me] in a duet with the original singer: builds (once) and plays
  /// the backing track with the singer's vocal on the other lines. Returns
  /// a message for the user when it cannot.
  Future<String?> singDuet(Voice me) async {
    if (song == null || lyrics.isEmpty) {
      return 'Cần xử lý xong bài và có lời trước.';
    }
    preparingDuet = true;
    _changed();
    try {
      if (!await _ensureVoices()) {
        return 'Không nghe ra hai giọng nam nữ trong bài. Hãy gán giọng '
            'cho từng câu rồi thử lại.';
      }
      final path = await duetMix(song!, mutedSpans(lyrics, voiceOf, me));
      if (_disposed) return null;
      await _switchTo(path);
      vocal = false;
      duetMe = me;
      return null;
    } on Object {
      return 'Không tạo được bản song ca.';
    } finally {
      preparingDuet = false;
      _changed();
    }
  }

  /// Voices for the line editor: those set, guessing the rest first.
  Future<Map<int, Voice>> voicesForEditing() async {
    if (!await _ensureVoices()) {
      voices = {for (final l in lyrics) l.start: Voice.both};
    }
    return Map.of(voices!);
  }

  /// Keeps voices set by hand, and rebuilds the duet mix if one plays.
  Future<String?> setVoices(Map<int, Voice> next) async {
    voices = Map.of(next);
    await saveVoices(song!, voices!);
    _changed();
    final me = duetMe;
    return me == null ? null : singDuet(me);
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
    earlyLyrics.dispose();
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
    bool video = false,
    int initialTone = 0,
  }) {
    final current = _session;
    if (current != null &&
        current.source == source &&
        current.video == video &&
        current.error == null) {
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
      video: video,
      initialTone: initialTone,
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
