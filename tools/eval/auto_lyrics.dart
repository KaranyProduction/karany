// ignore_for_file: avoid_print
// Can the app pick the right online lyrics by itself? For each song: search
// LRCLIB with the video title (as the app does), align every result to the
// recognized lyrics, and take the best-matching one. Also pairs each song's
// recognition with another song's results, to see how high a wrong pick
// scores.
//
//   dart run tools/eval/auto_lyrics.dart <results dir> [score]
// score: matched (share of lyric syllables matched), heard (share of
// recognized syllables matched) or f1 (both); "first:" prefix searches like
// findLyrics() instead of pooling every query.
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:karaoke_anything/lyrics_align.dart';
import 'package:karaoke_anything/lyrics_search.dart';

import 'evaluate.dart' show sameWords;

/// Share of the reference syllables (as a multiset) found in [lyrics].
double recall(String lyrics, List<TimedText> reference) {
  final have = <String, int>{};
  for (final s in syllables(lyrics)) {
    have[s.loose] = (have[s.loose] ?? 0) + 1;
  }
  var hit = 0, total = 0;
  for (final line in reference) {
    for (final s in syllables(line.text)) {
      total++;
      final n = have[s.loose] ?? 0;
      if (n > 0) {
        hit++;
        have[s.loose] = n - 1;
      }
    }
  }
  return hit / max(total, 1);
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
  // Results of every query for the title, not just the first that finds
  // something, so a wrong first query cannot hide the song.
  Future<List<LyricsMatch>> allResults(String title) async {
    final seen = <String>{}, out = <LyricsMatch>[];
    for (final q in lyricsQueries(title)) {
      for (final m in await searchLyrics(q)) {
        if (seen.add('${m.track}|${m.artist}|${m.lyrics.length}')) out.add(m);
      }
    }
    return out;
  }

  final mode = args.length > 1 ? args[1] : 'matched';
  final results = {
    for (final slug in slugs)
      slug: mode.startsWith('first:')
          ? await findLyrics(titles[slug]!)
          : await allResults(titles[slug]!),
  };
  final scoring = mode.replaceFirst('first:', '');
  double scoreOf(AlignedLyrics a) => switch (scoring) {
    'matched' => a.matched,
    'heard' => a.heardMatched,
    _ =>
      a.matched + a.heardMatched == 0
          ? 0
          : 2 * a.matched * a.heardMatched / (a.matched + a.heardMatched),
  };

  (LyricsMatch?, double) best(
    List<TimedText> heard,
    List<LyricsMatch> matches,
  ) {
    LyricsMatch? pick;
    var score = -1.0;
    for (final m in matches.take(20)) {
      final s = scoreOf(alignLyrics(heard, lyricLines(m.lyrics)));
      if (s > score) {
        score = s;
        pick = m;
      }
    }
    return (pick, score);
  }

  print(
    'bài                              kết quả  chọn                                  khớp   đúng bài',
  );
  final right = <double>[], wrong = <double>[];
  for (var i = 0; i < slugs.length; i++) {
    final slug = slugs[i];
    final reference = parseLrc(
      File('$root/data/$slug/lyrics.lrc').readAsStringSync(),
    );
    final (pick, score) = best(recognized[slug]!, results[slug]!);
    final ok = pick != null && recall(pick.lyrics, reference) >= 0.8;
    if (ok) right.add(score);
    print(
      '${slug.padRight(32)} ${'${results[slug]!.length}'.padLeft(6)}  '
      '${(pick == null ? '-' : '${pick.track} / ${pick.artist}').padRight(36).substring(0, 36)}  '
      '${(score * 100).toStringAsFixed(0).padLeft(4)}%  ${ok ? 'đúng' : 'SAI'}'
      '${pick == null ? '' : ' (${(recall(pick.lyrics, reference) * 100).toStringAsFixed(0)}% lời chuẩn)'}',
    );
    // Wrong song: this recognition against the next song's results.
    final other = slugs[(i + 1) % slugs.length];
    final (wrongPick, wrongScore) = best(recognized[slug]!, results[other]!);
    wrong.add(wrongScore);
    if (wrongScore >= 0.2) {
      print(
        '  nhầm: $slug + kết quả của $other -> ${wrongPick?.track} '
        '${(wrongScore * 100).round()}%',
      );
    }
  }
  // What the user sees with automatic lyrics: synced lyrics when they fit
  // this recording, else the picked lyrics aligned, else raw recognition.
  final songs = [
    for (final f in ['songs.json', 'songs_remix.json', 'songs_en.json'])
      ...jsonDecode(File('$root/$f').readAsStringSync()) as List,
  ];
  final length = {
    for (final s in songs)
      s['slug'] as String: Duration(
        milliseconds: ((s['duration'] as num) * 1000).round(),
      ),
  };
  var shownLines = 0, extra = 0, extraRemix = 0, remixLines = 0;
  final remixes = {
    for (final s in jsonDecode(
      File('$root/songs_remix.json').readAsStringSync(),
    ) as List)
      s['slug'] as String,
  };
  var lines = 0, raw1 = 0, raw2 = 0, auto1 = 0, auto2 = 0, synced = 0;
  // Songs whose first shown line starts over 2 s before singing does: the
  // lyrics run during the intro.
  final early = <String>[];
  for (final slug in slugs) {
    final heard = recognized[slug]!;
    // The app's own choice, as it applies it.
    final choice = chooseLyrics(heard, results[slug]!, length[slug]);
    if (choice?.synced ?? false) synced++;
    final shown = choice?.lines ?? heard;
    final reference = parseLrc(
      File('$root/data/$slug/lyrics.lrc').readAsStringSync(),
    );
    // Shown lines not sung then: no reference line with these words
    // within 3 s.
    if (choice != null) {
      for (final s in shown) {
        final sung = reference.any(
          (r) => sameWords(r.text, s.text) && (r.start - s.start).abs() <= 3000,
        );
        shownLines++;
        if (remixes.contains(slug)) remixLines++;
        if (!sung) {
          if (Platform.environment['SHOW_EXTRA'] != null) {
            print('  dư: $slug ${s.start} ${s.text}');
          }
          extra++;
          if (remixes.contains(slug)) extraRemix++;
        }
      }
    }
    if (shown.isNotEmpty &&
        reference.isNotEmpty &&
        shown.first.start < reference.first.start - 2000) {
      early.add(
        '$slug (${(shown.first.start / 1000).toStringAsFixed(1)}s, hát '
        '${(reference.first.start / 1000).toStringAsFixed(1)}s)',
      );
    }
    for (final line in parseLrc(
      File('$root/data/$slug/lyrics.lrc').readAsStringSync(),
    )) {
      lines++;
      int near(List<TimedText> on) => on
          .where((s) => sameWords(s.text, line.text))
          .map((s) => (s.start - line.start).abs())
          .fold(1 << 30, min);
      final r = near(heard), a = near(shown);
      if (r <= 1000) raw1++;
      if (r <= 2000) raw2++;
      if (a <= 1000) auto1++;
      if (a <= 2000) auto2++;
    }
  }
  String share(int n) => '${(n / lines * 100).toStringAsFixed(1)}%';
  print('\ncâu hiện đúng chữ và đúng lúc, $lines câu của ${slugs.length} bài:');
  print(
    '  lời nhận dạng thô (hiện tại):  ≤1s ${share(raw1)}  ≤2s ${share(raw2)}',
  );
  print(
    '  lời tự tìm và căn (đề xuất):   ≤1s ${share(auto1)}  ≤2s ${share(auto2)}'
    '  ($synced bài dùng mốc LRCLIB có sẵn)',
  );

  print(
    'câu dư (hiện mà không hát lúc đó): $extra / $shownLines câu'
    ' (${(extra / max(shownLines, 1) * 100).toStringAsFixed(1)}%), remix '
    '$extraRemix / $remixLines '
    '(${(extraRemix / max(remixLines, 1) * 100).toStringAsFixed(1)}%)',
  );
  print(
    'lời chạy trước khi hát (câu đầu sớm hơn 2s): ${early.length} bài'
    '${early.isEmpty ? '' : ': ${early.join(', ')}'}',
  );

  right.sort();
  wrong.sort();
  String pct(List<double> v) => v.map((x) => (x * 100).round()).join(' ');
  print('\nđiểm khớp khi chọn đúng bài: ${pct(right)}');
  print('điểm khớp khi ghép sai bài: ${pct(wrong)}');
}
