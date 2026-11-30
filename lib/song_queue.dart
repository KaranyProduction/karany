import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';

import 'cancel.dart';
import 'karaoke_engine.dart';
import 'live_song.dart';
import 'song_cache.dart';
import 'youtube.dart';

/// How a queued song plays: made into karaoke, or a karaoke video played as
/// it is.
enum QueueKind { karaoke, video }

/// A song waiting its turn.
class QueueItem {
  QueueItem({
    required this.source,
    required this.title,
    this.artist = '',
    this.kind = QueueKind.karaoke,
    this.singer = '',
    String? id,
  }) : id = id ?? '${DateTime.now().microsecondsSinceEpoch}';

  factory QueueItem.fromJson(Map<String, Object?> json) => QueueItem(
    id: json['id'] as String,
    source: json['source'] as String,
    title: json['title'] as String,
    artist: json['artist'] as String? ?? '',
    kind: QueueKind.values.byName(json['kind'] as String? ?? 'karaoke'),
    singer: json['singer'] as String? ?? '',
  );

  /// Unique within the queue; the same song can be queued twice.
  final String id;
  final String source;
  final String title;
  final String artist;
  final QueueKind kind;

  /// Who sings it, if anyone said; empty otherwise.
  final String singer;

  QueueItem withSinger(String name) => QueueItem(
    id: id,
    source: source,
    title: title,
    artist: artist,
    kind: kind,
    singer: name.trim(),
  );

  Map<String, Object?> toJson() => {
    'id': id,
    'source': source,
    'title': title,
    'artist': artist,
    'kind': kind.name,
    if (singer.isNotEmpty) 'singer': singer,
  };
}

/// Processing of one song, which a karaoke screen can take over while it
/// runs, as it does when the queue prepared the song ahead.
class SongJob {
  SongJob(this.source, this.title) {
    done = prepareSong(
      source,
      title,
      (text) => status.value = text,
      cancel: cancel,
      onLive: (song) => live.value = song,
    );
    done.then((_) => _finish(), onError: (_) => _finish());
  }

  final String source;
  final String title;
  final cancel = CancelToken();
  final status = ValueNotifier('Đang chuẩn bị…');

  /// The song while it is processed, to sing before it is done.
  final live = ValueNotifier<LiveSong?>(null);
  late final Future<Directory> done;
  bool finished = false;

  /// A screen took the job over and owns [live].
  bool adopted = false;

  void _finish() {
    finished = true;
    // Nobody sang along: release the half-processed track it held.
    if (!adopted) live.value?.dispose();
  }

  /// Stops the job and releases what nobody took over.
  void abandon() {
    cancel.cancel();
    if (!adopted) live.value?.dispose();
  }
}

/// The songs waiting to be sung, in order, kept across restarts. Prepares
/// the next one in the background so it is ready when its turn comes.
class SongQueue extends ChangeNotifier {
  SongQueue._();

  static final instance = SongQueue._();

  final List<QueueItem> _items = [];
  List<QueueItem> get items => List.unmodifiable(_items);

  /// Prepare the next song while the current one is sung. Heavy on weak
  /// phones, so it can be turned off.
  bool get prepareAhead => _prepareAhead;
  bool _prepareAhead = true;
  set prepareAhead(bool value) {
    _prepareAhead = value;
    if (!value) _cancelPrefetch();
    _changed();
  }

  SongJob? _prefetch;
  String? _prefetchId;

  /// Items whose karaoke is made, and items whose preparation failed.
  final _ready = <String>{};
  final _failed = <String>{};

  // A karaoke screen is processing its own song; preparing another now
  // would make it wait, as songs are processed one at a time.
  bool _foreground = false;

  File? _file;

  QueueItem? get next => _items.isEmpty ? null : _items.first;

  /// Names of recent singers, most recent first, offered when adding songs.
  List<String> get singers => List.unmodifiable(_singers);
  final _singers = <String>[];
  static const _maxSingers = 8;

  void _rememberSinger(String name) {
    if (name.isEmpty) return;
    _singers
      ..remove(name)
      ..insert(0, name);
    if (_singers.length > _maxSingers) _singers.removeLast();
  }

  /// Sets who sings the queued item [id]; an empty name clears it.
  void setSinger(String id, String name) {
    final index = _items.indexWhere((item) => item.id == id);
    if (index < 0) return;
    _items[index] = _items[index].withSinger(name);
    _rememberSinger(name.trim());
    notifyListeners();
    _save();
  }

  /// Loads the saved queue. Called once at start.
  Future<void> load() async {
    try {
      _file = File('${(await cacheRoot()).path}/queue.json');
      if (await _file!.exists()) {
        final data =
            jsonDecode(await _file!.readAsString()) as Map<String, Object?>;
        _items
          ..clear()
          ..addAll([
            for (final item in data['items'] as List? ?? const [])
              QueueItem.fromJson((item as Map).cast<String, Object?>()),
          ]);
        _prepareAhead = data['prepareAhead'] as bool? ?? true;
        _singers
          ..clear()
          ..addAll([
            for (final name in data['singers'] as List? ?? const []) '$name',
          ]);
      }
    } on Object {
      // A broken file starts an empty queue.
    }
    notifyListeners();
    _markMade();
  }

  void _changed() {
    notifyListeners();
    _save();
    _schedule();
  }

  Future<void> _save() async {
    final file = _file;
    if (file == null) return;
    try {
      await file.writeAsString(
        jsonEncode({
          'items': [for (final item in _items) item.toJson()],
          'prepareAhead': _prepareAhead,
          'singers': _singers,
        }),
      );
    } on Object {
      // Only loses the queue across a restart.
    }
  }

  /// YouTube songs already made are ready without preparing.
  Future<void> _markMade() async {
    try {
      final made = await cachedYoutubeIds();
      for (final item in _items) {
        if (item.kind == QueueKind.karaoke && isYoutubeLink(item.source)) {
          if (made.contains(await youtubeId(item.source))) _ready.add(item.id);
        }
      }
    } on Object {
      // Then they are prepared, which finds them in the cache quickly.
    }
    notifyListeners();
    _schedule();
  }

  /// Adds [item] at the end, or [next] to be sung first.
  void add(QueueItem item, {bool next = false}) {
    next ? _items.insert(0, item) : _items.add(item);
    _rememberSinger(item.singer);
    _changed();
    _markMade();
  }

  void remove(String id) {
    _items.removeWhere((item) => item.id == id);
    if (_prefetchId == id) _cancelPrefetch();
    _changed();
  }

  /// Moves the item at [from] so it ends up at [to].
  void move(int from, int to) {
    _items.insert(to, _items.removeAt(from));
    _changed();
  }

  void clear() {
    _items.clear();
    _cancelPrefetch();
    _changed();
  }

  /// Takes the next song off the queue to sing it.
  QueueItem? takeNext() {
    if (_items.isEmpty) return null;
    final item = _items.removeAt(0);
    _changed();
    return item;
  }

  /// What the queue screen shows under an item.
  String statusOf(QueueItem item) {
    if (item.kind == QueueKind.video) return 'Video karaoke, phát ngay';
    if (_ready.contains(item.id)) return 'Sẵn sàng';
    if (_prefetchId == item.id) return _prefetch!.status.value;
    if (_failed.contains(item.id)) {
      return 'Chưa chuẩn bị được, sẽ thử khi tới lượt';
    }
    return 'Chờ xử lý';
  }

  bool isReady(QueueItem item) =>
      item.kind == QueueKind.video || _ready.contains(item.id);

  /// The job preparing [source], for a karaoke screen to take over.
  SongJob? adopt(String source) {
    final job = _prefetch;
    if (job == null || job.source != source) return null;
    job.adopted = true;
    _prefetch = null;
    _prefetchId = null;
    job.status.removeListener(notifyListeners);
    notifyListeners();
    return job;
  }

  /// A karaoke screen starts processing [source]: anything else being
  /// prepared would hold it up, so it stops.
  void foregroundStarted(String source) {
    _foreground = true;
    if (_prefetch != null && _prefetch!.source != source) _cancelPrefetch();
  }

  /// The screen's song is processed (or failed); the next can be prepared.
  void foregroundFinished() {
    _foreground = false;
    _schedule();
  }

  void _cancelPrefetch() {
    final job = _prefetch;
    if (job == null) return;
    _prefetch = null;
    _prefetchId = null;
    job.status.removeListener(notifyListeners);
    job.abandon();
    notifyListeners();
  }

  /// Prepares the first karaoke song not yet made, one at a time.
  void _schedule() {
    if (!_prepareAhead || _foreground || _prefetch != null) return;
    QueueItem? item;
    for (final candidate in _items) {
      if (candidate.kind == QueueKind.karaoke &&
          !_ready.contains(candidate.id) &&
          !_failed.contains(candidate.id)) {
        item = candidate;
        break;
      }
    }
    if (item == null) return;
    final job = SongJob(item.source, item.title);
    final id = item.id;
    _prefetch = job;
    _prefetchId = id;
    job.status.addListener(notifyListeners);
    notifyListeners();
    job.done.then(
      (_) {
        if (_prefetch == job) {
          _ready.add(id);
          _prefetch = null;
          _prefetchId = null;
          job.status.removeListener(notifyListeners);
          notifyListeners();
          _schedule();
        }
      },
      onError: (Object error) {
        if (_prefetch == job) {
          if (error is! CancelledException) _failed.add(id);
          _prefetch = null;
          _prefetchId = null;
          job.status.removeListener(notifyListeners);
          notifyListeners();
          _schedule();
        }
      },
    );
  }
}
