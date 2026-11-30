import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:karaoke_anything/song_cache.dart';

CachedSong song(String name, int mb, int day) => CachedSong(
  dir: Directory('/cache/$name'),
  title: name,
  bytes: mb * 1024 * 1024,
  lastUsed: DateTime(2026, 1, day),
);

List<String> names(List<CachedSong> songs) =>
    songs.map((s) => s.title).toList();

void main() {
  const limit = 100 * 1024 * 1024;

  test('keeps everything under the limit', () {
    expect(songsToEvict([song('a', 40, 1), song('b', 60, 2)], limit), isEmpty);
  });

  test('evicts least recently used songs until the rest fit', () {
    final songs = [song('new', 50, 5), song('old', 40, 1), song('mid', 30, 3)];
    expect(names(songsToEvict(songs, limit)), ['old']);
  });

  test('evicts several songs when one is not enough', () {
    final songs = [
      song('a', 50, 1),
      song('b', 10, 2),
      song('c', 60, 3),
      song('d', 50, 4),
    ];
    expect(names(songsToEvict(songs, limit)), ['a', 'b', 'c']);
  });

  test('never evicts the song being opened', () {
    final songs = [song('current', 90, 1), song('other', 30, 2)];
    final evicted = songsToEvict(songs, limit, keep: '/cache/current');
    expect(names(evicted), ['other']);
  });

  test('tells which cached songs came from YouTube', () {
    CachedSong song(String name) => CachedSong(
      dir: Directory('/cache/$name'),
      title: 't',
      bytes: 0,
      lastUsed: DateTime(2026),
    );
    expect(cachedSource(song('${cachePrefix}ytv-abc')), (
      url: 'https://www.youtube.com/watch?v=abc',
      video: true,
    ));
    expect(cachedSource(song('${cachePrefix}yt-abc')), (
      url: 'https://www.youtube.com/watch?v=abc',
      video: false,
    ));
    expect(cachedSource(song('${cachePrefix}0f3a9c')), isNull);
  });
}
