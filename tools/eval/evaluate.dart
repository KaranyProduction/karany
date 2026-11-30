// ignore_for_file: avoid_print
// Scores recognized lyrics against the LRCLIB reference for each song.
//
//   dart run tools/eval/evaluate.dart <results dir> [options]
//     --songs songs_remix.json   song list (default songs.json)
//     --lyrics original          align the original song's lyrics, as a user
//                                would paste for a remix (default: the
//                                reference text of this exact version)
//     --lyrics original-once     the same with each repeated line kept once
//     --lyrics reference-once    the reference text with repeats kept once
//     --jump 4 --skip 8          alignment penalties for jumping back to an
//                                earlier line / extra for skipping ahead
//
// Text: syllable error rate (SER) of the raw recognition, exact and ignoring
// diacritics. Timing: aligns lyrics onto the recognition with
// lib/lyrics_align.dart, then for each reference line looks for a shown line
// with the same words and measures how far apart their starts are. This
// works when a remix repeats or drops sections.
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:karaoke_anything/lyrics_align.dart';

int editDistance(List<String> a, List<String> b) {
  var previous = List<int>.generate(b.length + 1, (j) => j);
  for (var i = 1; i <= a.length; i++) {
    final current = List<int>.filled(b.length + 1, 0)..[0] = i;
    for (var j = 1; j <= b.length; j++) {
      current[j] = min(
        min(previous[j] + 1, current[j - 1] + 1),
        previous[j - 1] + (a[i - 1] == b[j - 1] ? 0 : 1),
      );
    }
    previous = current;
  }
  return previous[b.length];
}

List<String> _loose(String text) => [for (final s in syllables(text)) s.loose];

/// Whether two lines carry the same words, allowing small differences in
/// how two lyric sources wrote them.
bool sameWords(String a, String b) {
  final x = _loose(a), y = _loose(b);
  return editDistance(x, y) <= max(1, (max(x.length, y.length) * 0.25).floor());
}

class Score {
  int sung = 0, errors = 0, looseErrors = 0, shown = 0, extra = 0;
  final timing = <int?>[]; // null: no shown line with these words
  double matched = 0;
}

String pct(num value) => '${(value * 100).toStringAsFixed(1)}%';

String seconds(num ms) => '${(ms / 1000).toStringAsFixed(2)}s';

double median(List<int> values) {
  if (values.isEmpty) return double.nan;
  final sorted = [...values]..sort();
  final mid = sorted.length ~/ 2;
  return sorted.length.isOdd
      ? sorted[mid].toDouble()
      : (sorted[mid - 1] + sorted[mid]) / 2;
}

String row(String name, Score s) {
  final found = [for (final e in s.timing) ?e];
  final abs = found.map((e) => e.abs()).toList();
  int within(int ms) => abs.where((e) => e <= ms).length;
  final n = max(s.timing.length, 1);
  return [
    name.padRight(30),
    pct(s.errors / s.sung).padLeft(7),
    pct(s.looseErrors / s.sung).padLeft(7),
    pct(s.matched).padLeft(7),
    seconds(median(abs)).padLeft(7),
    seconds(median(found)).padLeft(7),
    pct(within(500) / n).padLeft(7),
    pct(within(1000) / n).padLeft(7),
    pct(within(2000) / n).padLeft(7),
    pct(s.extra / max(s.shown, 1)).padLeft(7),
  ].join(' ');
}

void main(List<String> args) {
  if (args.isEmpty) {
    stderr.writeln(
      'usage: dart run tools/eval/evaluate.dart <results dir> '
      '[--songs file] [--lyrics original] [--jump n]',
    );
    exit(64);
  }
  String option(String name, String fallback) {
    final i = args.indexOf(name);
    return i >= 0 && i + 1 < args.length ? args[i + 1] : fallback;
  }

  final results = Directory(args.first);
  final songsFile = option('--songs', 'songs.json');
  final source = option('--lyrics', 'reference');
  final jump = int.tryParse(option('--jump', '')) ?? defaultJumpPenalty;
  final skip = int.tryParse(option('--skip', '')) ?? defaultSkipPenalty;
  final root = File(Platform.script.toFilePath()).parent;
  final songs = jsonDecode(File('${root.path}/$songsFile').readAsStringSync());
  print(
    '${'song'.padRight(30)}     SER  SER-kd  khớp  |lệch|   lệch  ≤0.5s    ≤1s'
    '    ≤2s   thừa',
  );
  final total = Score();
  var matchedSum = 0.0, count = 0;
  for (final song in songs as List) {
    final slug = song['slug'] as String;
    final hypFile = File('${results.path}/$slug.json');
    if (!hypFile.existsSync()) continue;
    final folder = '${root.path}/data/$slug';
    final reference = parseLrc(File('$folder/lyrics.lrc').readAsStringSync());
    final recognized = [
      for (final line in jsonDecode(hypFile.readAsStringSync()) as List)
        TimedText.fromJson(line as Map<String, Object?>),
    ];

    final score = Score();
    final sung = [for (final l in reference) ...syllables(l.text)];
    final heard = [for (final l in recognized) ...syllables(l.text)];
    score.sung = sung.length;
    score.errors = editDistance(
      [for (final s in heard) s.exact],
      [for (final s in sung) s.exact],
    );
    score.looseErrors = editDistance(
      [for (final s in heard) s.loose],
      [for (final s in sung) s.loose],
    );

    var lyrics = source.startsWith('reference')
        ? [for (final l in reference) l.text]
        : lyricLines(File('$folder/original.txt').readAsStringSync());
    if (source.endsWith('-once')) {
      // Lyric sites often write a chorus once and mark it "ĐK x2".
      final seen = <String>{};
      lyrics = [
        for (final l in lyrics)
          if (seen.add(_loose(l).join(' '))) l,
      ];
    }
    final aligned = alignLyrics(
      recognized,
      lyrics,
      jumpPenalty: jump,
      skipPenalty: skip,
    );
    score.matched = aligned.matched;
    for (final line in reference) {
      int? best;
      for (final shown in aligned.lines) {
        if (!sameWords(shown.text, line.text)) continue;
        final error = shown.start - line.start;
        if (best == null || error.abs() < best.abs()) best = error;
      }
      score.timing.add(best);
    }
    score.shown = aligned.lines.length;
    for (final shown in aligned.lines) {
      final real = reference.any(
        (line) =>
            (shown.start - line.start).abs() <= 3000 &&
            sameWords(shown.text, line.text),
      );
      if (!real) score.extra++;
    }
    print(row(slug, score));

    total.sung += score.sung;
    total.errors += score.errors;
    total.looseErrors += score.looseErrors;
    total.shown += score.shown;
    total.extra += score.extra;
    total.timing.addAll(score.timing);
    matchedSum += score.matched;
    count++;
  }
  total.matched = matchedSum / max(count, 1);
  print('-' * 100);
  print(row('TỔNG (${total.timing.length} câu)', total));
  print(
    '\nSER: âm tiết nhận sai so với lời chuẩn (SER-kd: không tính dấu). '
    'khớp: âm tiết lời được căn vào chữ nhận đúng.\n'
    '|lệch|, lệch: trung vị độ lệch đầu câu (âm = hiện sớm). ≤x: tỷ lệ câu '
    'chuẩn có câu cùng lời hiện lệch ≤x.\nthừa: tỷ lệ câu hiện ra không có '
    'câu chuẩn cùng lời trong ±3s.',
  );
}
