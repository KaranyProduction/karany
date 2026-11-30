// ignore_for_file: avoid_print
// Prints the first lines the app would show for one song, and where they
// come from, to look into lyrics that start too early.
//
//   dart run tools/eval/first_lines.dart <results dir> <slug>
import 'dart:convert';
import 'dart:io';

import 'package:karaoke_anything/lyrics_align.dart';
import 'package:karaoke_anything/lyrics_search.dart';

Future<void> main(List<String> args) async {
  final root = File(Platform.script.toFilePath()).parent.path;
  final slug = args[1];
  final titles = (jsonDecode(
    File('$root/data/titles.json').readAsStringSync(),
  ) as Map).cast<String, String>();
  final heard = [
    for (final l
        in jsonDecode(File('${args[0]}/$slug.json').readAsStringSync()) as List)
      TimedText.fromJson(l as Map<String, Object?>),
  ];
  final seen = <String>{}, results = <LyricsMatch>[];
  for (final q in lyricsQueries(titles[slug]!)) {
    for (final m in await searchLyrics(q)) {
      if (seen.add('${m.track}|${m.artist}|${m.lyrics.length}')) results.add(m);
    }
  }
  final songs = [
    for (final f in ['songs.json', 'songs_remix.json', 'songs_en.json'])
      ...jsonDecode(File('$root/$f').readAsStringSync()) as List,
  ];
  final song = songs.firstWhere((s) => s['slug'] == slug) as Map;
  final length = Duration(
    milliseconds: ((song['duration'] as num) * 1000).round(),
  );
  final choice = chooseLyrics(heard, results, length);
  print(
    'heard: ${heard.take(4).map((l) => '${l.start} ${l.text}').join(' | ')}',
  );
  print(
    'choice: ${choice?.match.track} / ${choice?.match.artist} synced=${choice?.synced}',
  );
  for (final l in (choice?.lines ?? heard).take(12)) {
    print('  ${l.start}-${l.end} ${l.text}');
  }
}
