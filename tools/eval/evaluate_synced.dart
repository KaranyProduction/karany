// ignore_for_file: avoid_print
// Checks fitSyncedLyrics(): does it accept synced lyrics made for this
// recording, fix a constant shift, and reject another version's timing?
//
//   dart run tools/eval/evaluate_synced.dart <results dir> [--songs file]
//
// For each case: how often the synced lyrics were accepted, and the share
// of reference lines shown within 1 s / 2 s by the whole pipeline (synced
// lyrics if accepted, otherwise aligning their words as before).
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:karaoke_anything/lyrics_align.dart';

import 'evaluate.dart' show sameWords;

class Tally {
  int songs = 0, accepted = 0, lines = 0, within1 = 0, within2 = 0;

  void add(List<TimedText> shown, List<TimedText> reference, bool used) {
    songs++;
    if (used) accepted++;
    for (final line in reference) {
      lines++;
      var best = 1 << 30;
      for (final s in shown) {
        if (sameWords(s.text, line.text)) {
          best = min(best, (s.start - line.start).abs());
        }
      }
      if (best <= 1000) within1++;
      if (best <= 2000) within2++;
    }
  }

  @override
  String toString() =>
      'nhận ${'$accepted/$songs'.padLeft(5)}   ≤1s ${(within1 / lines * 100).toStringAsFixed(1).padLeft(5)}%'
      '   ≤2s ${(within2 / lines * 100).toStringAsFixed(1).padLeft(5)}%';
}

void main(List<String> args) {
  final results = args.first;
  final i = args.indexOf('--songs');
  final songsFile = i >= 0 ? args[i + 1] : 'songs.json';
  final root = File(Platform.script.toFilePath()).parent.path;
  final songs = jsonDecode(File('$root/$songsFile').readAsStringSync()) as List;
  final cases = {
    'A đúng bản': Tally(),
    'B đúng bản, lệch 7s': Tally(),
    'C remix + giờ bài gốc': Tally(),
    '  (căn lời, không dùng giờ có sẵn)': Tally(),
  };
  for (final song in songs) {
    final slug = song['slug'];
    final folder = '$root/data/$slug';
    final hyp = File('$results/$slug.json');
    if (!hyp.existsSync()) continue;
    final recognized = [
      for (final l in jsonDecode(hyp.readAsStringSync()) as List)
        TimedText.fromJson(l as Map<String, Object?>),
    ];
    final reference = parseLrc(File('$folder/lyrics.lrc').readAsStringSync());

    void run(String name, List<TimedText> synced) {
      final fit = fitSyncedLyrics(recognized, synced);
      final shown =
          fit?.lines ??
          alignLyrics(recognized, [for (final l in synced) l.text]).lines;
      cases[name]!.add(shown, reference, fit != null);
      if (name.startsWith('B') &&
          fit != null &&
          (fit.offset + 7000).abs() > 1500) {
        print('  $slug: lệch 7s nhưng tìm ra ${fit.offset} ms');
      }
    }

    run('A đúng bản', reference);
    run('B đúng bản, lệch 7s', [
      for (final l in reference)
        TimedText(l.start + 7000, l.end + 7000, l.text),
    ]);
    final original = File('$folder/original.lrc');
    if (original.existsSync()) {
      run('C remix + giờ bài gốc', parseLrc(original.readAsStringSync()));
      final aligned = alignLyrics(recognized, [
        for (final l in parseLrc(original.readAsStringSync())) l.text,
      ]).lines;
      cases['  (căn lời, không dùng giờ có sẵn)']!.add(
        aligned,
        reference,
        false,
      );
    }
  }
  for (final e in cases.entries) {
    if (e.value.songs > 0) print('${e.key.padRight(36)} ${e.value}');
  }
}
