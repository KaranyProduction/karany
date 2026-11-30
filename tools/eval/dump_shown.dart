// ignore_for_file: avoid_print
// Prints the lines the app would show for every eval song, to compare
// lyric timing between two versions of the code.
//
//   dart run tools/eval/dump_shown.dart <results dir>
import 'dart:convert';
import 'dart:io';

import 'package:karaoke_anything/lyrics_align.dart';
import 'package:karaoke_anything/lyrics_search.dart';

Future<void> main(List<String> args) async {
  final root = File(Platform.script.toFilePath()).parent.path;
  final titles = (jsonDecode(
    File('$root/data/titles.json').readAsStringSync(),
  ) as Map).cast<String, String>();
  final songs = [
    for (final f in ['songs.json', 'songs_remix.json', 'songs_en.json'])
      ...jsonDecode(File('$root/$f').readAsStringSync()) as List,
  ];
  for (final slug in titles.keys) {
    final heard = [
      for (final l in jsonDecode(
        File('${args[0]}/$slug.json').readAsStringSync(),
      ) as List)
        TimedText.fromJson(l as Map<String, Object?>),
    ];
    final seen = <String>{}, results = <LyricsMatch>[];
    for (final q in lyricsQueries(titles[slug]!)) {
      for (final m in await searchLyrics(q)) {
        if (seen.add('${m.track}|${m.artist}|${m.lyrics.length}')) {
          results.add(m);
        }
      }
    }
    final song = songs.firstWhere((s) => s['slug'] == slug) as Map;
    final choice = chooseLyrics(
      heard,
      results,
      Duration(milliseconds: ((song['duration'] as num) * 1000).round()),
    );
    for (final l in choice?.lines ?? heard) {
      print('$slug ${l.start} ${l.text}');
    }
  }
}
