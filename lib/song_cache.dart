import 'dart:convert';
import 'dart:io';

import 'package:path_provider/path_provider.dart';

/// Bump when the files stored per song or the cache key change.
/// Folders with an older prefix are deleted.
const cachePrefix = 'karaoke-v3-';

/// Processed songs are evicted, least recently used first, above this size.
const maxCacheBytes = 500 * 1024 * 1024;

const _meta = 'meta.json';

class CachedSong {
  CachedSong({
    required this.dir,
    required this.title,
    required this.bytes,
    required this.lastUsed,
  });

  final Directory dir;
  final String title;
  final int bytes;
  final DateTime lastUsed;
}

Future<Directory> cacheRoot() => getApplicationSupportDirectory();

Future<int> directorySize(Directory dir) async {
  if (!await dir.exists()) return 0;
  var total = 0;
  await for (final entity in dir.list(recursive: true, followLinks: false)) {
    if (entity is File) total += await entity.length();
  }
  return total;
}

/// Writes [dir]'s metadata: its [title] and the [language] it is sung in
/// ("vi" or "en"), as now used.
Future<void> writeSongMeta(
  Directory dir,
  String title, {
  String language = 'vi',
}) => File('${dir.path}/$_meta').writeAsString(
  jsonEncode({
    'title': title,
    'language': language,
    'lastUsed': DateTime.now().millisecondsSinceEpoch,
  }),
);

/// Records that [dir] was opened so eviction keeps recently sung songs.
Future<void> touchSong(Directory dir, String fallbackTitle) async {
  final file = File('${dir.path}/$_meta');
  Map<String, Object?> data;
  try {
    data = (jsonDecode(await file.readAsString()) as Map)
        .cast<String, Object?>();
  } on Object {
    data = {'title': fallbackTitle};
  }
  data['lastUsed'] = DateTime.now().millisecondsSinceEpoch;
  await file.writeAsString(jsonEncode(data));
}

Future<CachedSong?> _read(Directory dir) async {
  try {
    final data =
        jsonDecode(await File('${dir.path}/$_meta').readAsString()) as Map;
    return CachedSong(
      dir: dir,
      title: data['title'] as String,
      bytes: await directorySize(dir),
      lastUsed: DateTime.fromMillisecondsSinceEpoch(data['lastUsed'] as int),
    );
  } on Object {
    return null;
  }
}

/// Title of the YouTube video [id] if it is already made into karaoke.
Future<String?> cachedYoutubeTitle(String id) async {
  final root = await cacheRoot();
  return (await _read(Directory('${root.path}/${cachePrefix}yt-$id')))?.title;
}

/// What a cached song came from, from its folder name: a YouTube video made
/// into karaoke, or downloaded as a karaoke video; null for audio files,
/// which are kept by content, not by where they were.
({String url, bool video})? cachedSource(CachedSong song) {
  final name = song.dir.path.split('/').last;
  if (!name.startsWith(cachePrefix)) return null;
  final key = name.substring(cachePrefix.length);
  for (final (prefix, video) in [('ytv-', true), ('yt-', false)]) {
    if (key.startsWith(prefix)) {
      return (
        url: 'https://www.youtube.com/watch?v=${key.substring(prefix.length)}',
        video: video,
      );
    }
  }
  return null;
}

/// IDs of YouTube videos already made into karaoke.
Future<Set<String>> cachedYoutubeIds() async {
  final root = await cacheRoot();
  const prefix = '${cachePrefix}yt-';
  return {
    await for (final entity in root.list(followLinks: false))
      if (entity is Directory && entity.path.split('/').last.startsWith(prefix))
        entity.path.split('/').last.substring(prefix.length),
  };
}

/// Processed songs, most recently used first.
Future<List<CachedSong>> listCachedSongs() async {
  final root = await cacheRoot();
  final songs = <CachedSong>[];
  await for (final entity in root.list(followLinks: false)) {
    if (entity is! Directory) continue;
    if (!entity.path.split('/').last.startsWith(cachePrefix)) continue;
    final song = await _read(entity);
    // Folders without metadata are incomplete or corrupt; drop them.
    if (song == null) {
      await entity.delete(recursive: true);
    } else {
      songs.add(song);
    }
  }
  songs.sort((a, b) => b.lastUsed.compareTo(a.lastUsed));
  return songs;
}

/// Picks songs to delete so the rest fit in [limit], oldest first.
/// The song in [keep] is never picked.
List<CachedSong> songsToEvict(
  List<CachedSong> songs,
  int limit, {
  String? keep,
}) {
  var total = songs.fold(0, (sum, s) => sum + s.bytes);
  final oldestFirst = [...songs]
    ..sort((a, b) => a.lastUsed.compareTo(b.lastUsed));
  final evict = <CachedSong>[];
  for (final song in oldestFirst) {
    if (total <= limit) break;
    if (song.dir.path == keep) continue;
    evict.add(song);
    total -= song.bytes;
  }
  return evict;
}

Future<void> enforceCacheLimit({Directory? keep}) async {
  final songs = await listCachedSongs();
  for (final song in songsToEvict(songs, maxCacheBytes, keep: keep?.path)) {
    await song.dir.delete(recursive: true);
  }
}

/// Removes leftovers that no current code reads: interrupted work folders
/// and songs cached in an older format. Call only while nothing is processing.
Future<void> removeStaleFolders() async {
  final root = await cacheRoot();
  await for (final entity in root.list(followLinks: false)) {
    if (entity is! Directory) continue;
    final name = entity.path.split('/').last;
    final legacy =
        name.startsWith('karaoke-v') && !name.startsWith(cachePrefix);
    if (name.startsWith('song-') || legacy) {
      await entity.delete(recursive: true);
    }
  }
}
