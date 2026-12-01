// Finds a song's lyrics on LRCLIB (https://lrclib.net), a free, open lyrics
// database. Remixes reuse the original song's words, so the search drops
// remix wording from the title and prefers the original recording.
import 'dart:convert';
import 'dart:io';

import 'app_links.dart';
import 'lyrics_align.dart';

/// Words in video and file titles that describe a version, not the song.
final _versionWords = RegExp(
  // Lookarounds instead of \b, which only knows ASCII letters.
  r'(?<![\p{L}\p{N}])(remix|vinahouse|house|edm|speed ?up|sped ?up|slowed|'
  r'reverb|lo-?fi|nightcore|tiktok|hot|ver\.?|version|official|mv|m/v|'
  r'audio|music|lyrics?|video|visualizer|karaoke|beat|cover|full|hd|4k|nhạc trẻ|'
  r'nhạc)(?![\p{L}\p{N}])',
  caseSensitive: false,
  unicode: true,
);
final _brackets = RegExp(r'[(\[「【{][^)\]」】}]*[)\]」】}]');
final _extension = RegExp(
  r'\.(mp3|m4a|aac|wav|flac|ogg|opus|webm)$',
  caseSensitive: false,
);

/// Search queries for the song behind [title], best first. "Hoa Cưới (DJ
/// Bibo Remix) - Đạt Long Vinh | Nhạc Hot TikTok" gives "Hoa Cưới Đạt Long
/// Vinh", then "Hoa Cưới" and "Đạt Long Vinh" alone in case the artist is written
/// differently (LRCLIB matches accents exactly: "Thùy" is not "Thuỳ").
List<String> lyricsQueries(String title) {
  var text = composeLowercase(title.replaceAll(_extension, ''));
  // Text after "|" is usually channel or playlist noise.
  text = text.split('|').first;
  // "Song - Artist" or "Artist - Song": try each part on its own too.
  final parts = text.split(RegExp(r'\s[-–]\s'));
  // "Trống Cơm, Dân ca quan họ" or "Karaoke: Trống Cơm": the song is often
  // one of the pieces between commas and colons, after the dashed parts.
  final pieces = [for (final part in parts) ...part.split(RegExp('[,:;]'))];
  return {
    _clean(text),
    if (parts.length > 1) ...parts.map(_clean),
    if (pieces.length > parts.length) ...pieces.map(_clean),
  }.where((q) => q.isNotEmpty).toList();
}

String _clean(String text) {
  text = text.replaceAll(_brackets, ' ');
  text = text.replaceAll(_versionWords, ' ');
  // "A x B", "ft.", "feat." join artists; keep the names, drop the joiners.
  text = text.replaceAll(
    RegExp(r'\s(x|ft\.?|feat\.?|&|-|–|/)\s', caseSensitive: false),
    ' ',
  );
  text = text.replaceAll(RegExp(r'[_#"“”,:;!?]'), ' ');
  return text.replaceAll(RegExp(r'\s+'), ' ').trim();
}

class LyricsMatch {
  const LyricsMatch({
    required this.track,
    required this.artist,
    required this.duration,
    required this.lyrics,
    this.synced = const [],
  });

  final String track;
  final String artist;
  final Duration duration;

  /// Plain lyrics, one line per sung line.
  final String lyrics;

  /// Lines with times, if LRCLIB has synced lyrics for this recording.
  final List<TimedText> synced;

  /// Whether the synced lyrics may fit a recording of [length]: LRCLIB
  /// timings belong to one recording, and lengths must roughly agree.
  bool fits(Duration? length) =>
      synced.isNotEmpty &&
      length != null &&
      (duration - length).abs() <= const Duration(seconds: 3);

  bool get isRemix => _versionWords.hasMatch(track);
}

/// Turns LRCLIB search results into matches: entries with lyrics only, the
/// original recording before remixes, one entry per song and artist.
List<LyricsMatch> parseLyricsResults(List<Object?> rows) {
  final matches = <LyricsMatch>[];
  final seen = <String>{};
  for (final row in rows.cast<Map<String, Object?>>()) {
    final synced = parseLrc((row['syncedLyrics'] as String?) ?? '');
    var lyrics = (row['plainLyrics'] as String?)?.trim() ?? '';
    if (lyrics.isEmpty) {
      // Some entries only have timed lyrics; keep their words.
      lyrics = [for (final line in synced) line.text].join('\n');
    }
    if (syllables(lyrics).length < 10) continue;
    final match = LyricsMatch(
      track: (row['trackName'] as String?) ?? '',
      artist: (row['artistName'] as String?) ?? '',
      duration: Duration(
        milliseconds: (((row['duration'] as num?) ?? 0) * 1000).round(),
      ),
      lyrics: lyrics,
      synced: synced,
    );
    final key = [
      for (final s in syllables('${match.track} ${match.artist}')) s.loose,
    ].join(' ');
    if (seen.add(key)) matches.add(match);
  }
  // Stable: LRCLIB's relevance order is kept within each group.
  return [
    ...matches.where((m) => !m.isRemix),
    ...matches.where((m) => m.isRemix),
  ];
}

/// Looks up lyrics for a song or video [title], trying each of
/// [lyricsQueries] until one finds something. Used for the list the user
/// picks from; automatic lookup uses [searchAllLyrics].
Future<List<LyricsMatch>> findLyrics(String title) async {
  for (final query in lyricsQueries(title)) {
    final matches = await searchLyrics(query);
    if (matches.isNotEmpty) return matches;
  }
  return const [];
}

/// Searches LRCLIB. Sends only [query] (a song title) to lrclib.net.
Future<List<LyricsMatch>> searchLyrics(String query) async {
  final client = HttpClient()..connectionTimeout = const Duration(seconds: 15);
  try {
    final uri = Uri.https('lrclib.net', '/api/search', {'q': query});
    final request = await client.getUrl(uri);
    // LRCLIB asks clients to identify themselves.
    // LRCLIB asks clients to name themselves and link their homepage.
    request.headers.set(HttpHeaders.userAgentHeader, 'Karany ($websiteUrl)');
    final response = await request.close().timeout(const Duration(seconds: 20));
    if (response.statusCode != 200) {
      throw StateError('Không tìm được lời (HTTP ${response.statusCode}).');
    }
    final body = await response.transform(utf8.decoder).join();
    return parseLyricsResults(jsonDecode(body) as List<Object?>);
  } on SocketException {
    throw StateError(
      'Không kết nối được tới LRCLIB. Kiểm tra mạng rồi thử lại.',
    );
  } on HandshakeException {
    throw StateError(
      'Không kết nối được tới LRCLIB. Kiểm tra mạng rồi thử lại.',
    );
  } finally {
    client.close(force: true);
  }
}

/// Results of every query for [title] (see [lyricsQueries]), not only the
/// first that finds something, so a poor first query cannot hide the song.
Future<List<LyricsMatch>> searchAllLyrics(String title) async {
  final seen = <String>{};
  final all = <LyricsMatch>[];
  for (final query in lyricsQueries(title)) {
    for (final match in await searchLyrics(query)) {
      if (seen.add('${match.track}|${match.artist}|${match.lyrics.length}')) {
        all.add(match);
      }
    }
  }
  return all;
}

/// Lyrics chosen for a recording, with their times.
class LyricsChoice {
  const LyricsChoice(
    this.match,
    this.lines,
    this.synced,
    this.score, [
    this.heard = const [],
  ]);

  final LyricsMatch match;
  final List<TimedText> lines;

  /// For each of [lines], the share of its syllables heard in the
  /// recognition: 0 for a line nobody was heard singing.
  final List<double> heard;

  /// Whether the times are LRCLIB's own, checked against the recording.
  final bool synced;

  /// Share of recognized syllables the lyrics account for, 0 to 1.
  final double score;
}

/// How well online lyrics fit a song's recognition.
class LyricsFit {
  const LyricsFit(this.heard, this.lyrics);

  factory LyricsFit.of(AlignedLyrics aligned) =>
      LyricsFit(aligned.heardMatched, aligned.matched);

  /// Share of recognized syllables the lyrics account for, 0 to 1.
  final double heard;

  /// Share of the lyrics matched to something recognized, 0 to 1.
  final double lyrics;

  /// Whether these are very likely the song's lyrics. In tools/eval (25
  /// songs, Vietnamese and English) the right lyrics covered 33-96% of the
  /// recognition with 25-94% of their words matched; another song's lyrics
  /// at most 30% and 13%. Long lyrics of another song can cover much of an
  /// English recognition through common words ("you", "the"), but few of
  /// their own words then match, hence both limits.
  bool get good => heard >= autoLyricsThreshold && lyrics >= minLyricsMatched;
}

/// Minimum [LyricsFit.heard] to use lyrics without asking.
const autoLyricsThreshold = 0.3;

/// Minimum [LyricsFit.lyrics] to use lyrics without asking.
const minLyricsMatched = 0.2;

/// Results whose coverage is within this of the best count as the same
/// lyrics: several uploads of one song share its words.
const _tie = 0.03;

/// Orders results: likely lyrics first, by coverage; among those as good as
/// the best, synced lyrics for a recording of [length] first.
List<(LyricsMatch, LyricsFit)> rankLyrics(
  List<(LyricsMatch, LyricsFit)> scored,
  Duration? length,
) {
  final sorted = [...scored]
    ..sort((a, b) {
      if (a.$2.good != b.$2.good) return a.$2.good ? -1 : 1;
      return b.$2.heard.compareTo(a.$2.heard);
    });
  if (sorted.isEmpty) return sorted;
  final best = sorted.first.$2;
  bool top((LyricsMatch, LyricsFit) r) =>
      r.$2.good == best.good &&
      r.$2.heard >= best.heard - _tie &&
      r.$1.fits(length);
  return [...sorted.where(top), ...sorted.where((r) => !top(r))];
}

/// Picks the result whose words account for most of [recognized], if it is
/// [LyricsFit.good], and times it: with its own synced times if they fit
/// [length] and agree with the recognition, else by alignment. Among results
/// as good as the best, synced ones that fit win. Null if nothing is good.
/// Chose the right lyrics for 25 of 25 songs in tools/eval/auto_lyrics.dart.
LyricsChoice? chooseLyrics(
  List<TimedText> recognized,
  List<LyricsMatch> matches,
  Duration? length,
) {
  final ranked = rankLyrics([
    for (final match in matches.take(20))
      (match, LyricsFit.of(alignLyrics(recognized, lyricLines(match.lyrics)))),
  ], length);
  if (ranked.isEmpty || !ranked.first.$2.good) return null;
  final best = ranked.first.$2.heard;
  for (final (match, fit) in ranked) {
    if (!fit.good || fit.heard < best - _tie) break;
    if (!match.fits(length)) continue;
    final choice = timeLyrics(recognized, match, length, score: fit.heard);
    if (choice.synced) return choice;
  }
  return timeLyrics(recognized, ranked.first.$1, length, score: best);
}

/// Recognized syllables after which [chooseEarlyLyrics] has heard enough:
/// lyrics that do not fit by then are not this song's.
const earlyLyricsGiveUp = 100;

/// Lyrics for a song still being processed: the result whose words account
/// for most of the lines [recognized] so far, aligned to them up to where
/// recognition has reached. Null until one clearly fits.
///
/// A few lines are easily matched by chance, so this asks more than
/// [chooseLyrics]. In tools/eval/partial_lyrics.dart (25 songs cut at 20 to
/// 90 s), another song's lyrics covered up to 70% of 10 syllables, but at
/// most 47% from 40 syllables on and 28% from 100; the right lyrics of
/// Vietnamese songs mostly covered 75% or more.
LyricsChoice? chooseEarlyLyrics(
  List<TimedText> recognized,
  List<LyricsMatch> matches,
) {
  if (recognized.isEmpty) return null;
  final heard = recognized.fold(0, (n, l) => n + syllables(l.text).length);
  final needed = heard >= earlyLyricsGiveUp
      ? 0.45
      : heard >= 40
      ? 0.6
      : null;
  if (needed == null) return null;
  LyricsMatch? best;
  AlignedLyrics? aligned;
  for (final match in matches.take(20)) {
    final a = alignLyrics(recognized, lyricLines(match.lyrics));
    if (aligned == null || a.heardMatched > aligned.heardMatched) {
      best = match;
      aligned = a;
    }
  }
  if (best == null || aligned == null || aligned.heardMatched < needed) {
    return null;
  }
  // Lines past what was recognized are only guessed: shown once heard.
  final reached = recognized.last.end;
  final (lines, shares) = _withoutFlashes(aligned.lines, aligned.lineMatched);
  final kept = <TimedText>[], keptShares = <double>[];
  for (var i = 0; i < lines.length; i++) {
    if (lines[i].start >= reached) break;
    kept.add(lines[i]);
    keptShares.add(shares[i]);
  }
  return LyricsChoice(best, kept, false, aligned.heardMatched, keptShares);
}

/// Times [match] for this recording: its synced times when they fit,
/// otherwise its words aligned to [recognized].
LyricsChoice timeLyrics(
  List<TimedText> recognized,
  LyricsMatch match,
  Duration? length, {
  double? score,
}) {
  final fitted = match.fits(length)
      ? fitSyncedLyrics(recognized, match.synced)
      : null;
  if (fitted != null) {
    final (lines, heard) = _withoutFlashes(fitted.lines, fitted.heard);
    return LyricsChoice(match, lines, true, score ?? 1, heard);
  }
  final aligned = alignLyrics(recognized, lyricLines(match.lyrics));
  final (lines, heard) = _withoutFlashes(aligned.lines, aligned.lineMatched);
  return LyricsChoice(
    match,
    lines,
    false,
    score ?? aligned.heardMatched,
    heard,
  );
}

/// Lines nobody was heard singing that timing squeezed into less than
/// this would only flash by: ad-libs written into the lyrics ("Yeah, no no
/// no", "Baby, baby") that the recording does not have.
const _flashMs = 1000;

/// [lines] without those that would only flash by; see [_flashMs].
/// Dropping every line not heard instead lost five sung lines for each one
/// not sung (tools/eval/auto_lyrics.dart): recognition misses quiet or fast
/// singing.
(List<TimedText>, List<double>) _withoutFlashes(
  List<TimedText> lines,
  List<double> heard,
) {
  final kept = <TimedText>[], keptHeard = <double>[];
  for (var i = 0; i < lines.length; i++) {
    final share = i < heard.length ? heard[i] : 1.0;
    if (share == 0 && lines[i].end - lines[i].start < _flashMs) continue;
    kept.add(lines[i]);
    keptHeard.add(share);
  }
  return (kept, keptHeard);
}
