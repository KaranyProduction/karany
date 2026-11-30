// ignore_for_file: avoid_print
// Writes syllable start times for each song, three ways, for
// word_onsets.py: from the alignment (what the app highlights), spread
// evenly over each line, and at random within each line.
//
//   dart run tools/eval/dump_words.dart <results dir> <out.json>
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:karaoke_anything/lyrics_align.dart';

void main(List<String> args) {
  final root = File(Platform.script.toFilePath()).parent.path;
  final random = Random(1);
  final out = <String, Object>{};
  for (final file in ['songs.json', 'songs_remix.json']) {
    for (final song
        in jsonDecode(File('$root/$file').readAsStringSync()) as List) {
      final slug = song['slug'] as String;
      final folder = '$root/data/$slug';
      final recognized = [
        for (final l in jsonDecode(
          File('${args[0]}/$slug.json').readAsStringSync(),
        ) as List)
          TimedText.fromJson(l as Map<String, Object?>),
      ];
      final original = File('$folder/original.txt');
      final lyrics = original.existsSync()
          ? lyricLines(original.readAsStringSync())
          : [
              for (final l in parseLrc(
                File('$folder/lyrics.lrc').readAsStringSync(),
              ))
                l.text,
            ];
      final lines = alignLyrics(recognized, lyrics).lines;
      final aligned = <int>[], even = <int>[], shuffled = <int>[];
      for (final line in lines) {
        final starts = syllableStarts(line);
        aligned.addAll(starts);
        even.addAll(syllableStarts(TimedText(line.start, line.end, line.text)));
        for (var k = 0; k < starts.length; k++) {
          shuffled.add(
            line.start + random.nextInt(max(1, line.end - line.start)),
          );
        }
      }
      out[slug] = {'aligned': aligned, 'even': even, 'random': shuffled};
    }
  }
  File(args[1]).writeAsStringSync(jsonEncode(out));
  print('${out.length} bài');
}
