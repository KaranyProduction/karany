// ignore_for_file: avoid_print
// Can the app pick the right online lyrics while a song is still being
// processed, from the lines recognized so far? For each song and each cut
// (recognition up to N s), scores every LRCLIB result against the partial
// recognition, and pairs it with another song's results to see how high a
// wrong pick scores.
//
//   dart run tools/eval/partial_lyrics.dart <results dir>
import 'dart:convert';
import 'dart:io';

import 'package:karaoke_anything/lyrics_align.dart';
import 'package:karaoke_anything/lyrics_search.dart';

import 'auto_lyrics.dart' show recall;

/// Share of recognized syllables matched, and share of the lyric syllables
/// matched among the lines up to the last one heard.
(double, double) partialFit(List<TimedText> heard, LyricsMatch match) {
  final aligned = alignLyrics(heard, lyricLines(match.lyrics));
  var last = -1;
  for (var i = 0; i < aligned.lines.length; i++) {
    if (aligned.lineMatched[i] > 0) last = i;
  }
  var hit = 0.0, total = 0;
  for (var i = 0; i <= last; i++) {
    final n = syllables(aligned.lines[i].text).length;
    hit += aligned.lineMatched[i] * n;
    total += n;
  }
  return (aligned.heardMatched, total == 0 ? 0 : hit / total);
}

Future<void> main(List<String> args) async {
  final root = File(Platform.script.toFilePath()).parent.path;
  final titles = (jsonDecode(
    File('$root/data/titles.json').readAsStringSync(),
  ) as Map).cast<String, String>();
  final slugs = titles.keys.toList();
  final recognized = {
    for (final slug in slugs)
      slug: [
        for (final l in jsonDecode(
          File('${args.first}/$slug.json').readAsStringSync(),
        ) as List)
          TimedText.fromJson(l as Map<String, Object?>),
      ],
  };
  final results = <String, List<LyricsMatch>>{};
  for (final slug in slugs) {
    for (var attempt = 0; ; attempt++) {
      try {
        results[slug] = await searchAllLyrics(titles[slug]!);
        break;
      } on Object {
        if (attempt > 3) rethrow;
        await Future<void>.delayed(const Duration(seconds: 5));
      }
    }
  }
  for (final cut in [20, 30, 45, 60, 90]) {
    print('\n== lời nhận dạng tới ${cut}s');
    for (var i = 0; i < slugs.length; i++) {
      final slug = slugs[i];
      final reference = parseLrc(
        File('$root/data/$slug/lyrics.lrc').readAsStringSync(),
      );
      final heard = [
        for (final l in recognized[slug]!)
          if (l.end <= cut * 1000) l,
      ];
      final count = heard.fold(0, (n, l) => n + syllables(l.text).length);
      String best(List<LyricsMatch> matches, {bool right = false}) {
        LyricsMatch? pick;
        var fit = (-1.0, 0.0);
        for (final m in matches.take(20)) {
          final f = partialFit(heard, m);
          if (f.$1 > fit.$1) {
            fit = f;
            pick = m;
          }
        }
        final ok = pick != null && recall(pick.lyrics, reference) >= 0.8;
        return '${(fit.$1 * 100).round().toString().padLeft(3)}% '
            '${(fit.$2 * 100).round().toString().padLeft(3)}%'
            '${right ? (ok ? ' đúng' : ' SAI ') : ''}';
      }

      final other = slugs[(i + 1) % slugs.length];
      print(
        '${slug.padRight(32)} ${'$count'.padLeft(4)} âm tiết  '
        'đúng bài: ${best(results[slug]!, right: true)}   '
        'bài khác: ${best(results[other]!)}',
      );
    }
  }
}
