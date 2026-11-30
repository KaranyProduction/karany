// Fits known lyrics onto the timeline of recognized lyrics.
//
// Speech recognition gets many sung words wrong, but the words it gets right
// still mark where the song is. Aligning the recognized syllables with the
// real lyrics transfers those times to the real text.
//
// Pure Dart (no Flutter) so tools/eval/evaluate.dart can run it on a Mac.
import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

import 'latin_decompositions.dart';

/// A line of text with its time in the song, in milliseconds.
class TimedText {
  const TimedText(this.start, this.end, this.text, [this.words = const []]);

  factory TimedText.fromJson(Map<String, Object?> json) => TimedText(
    json['start'] as int,
    json['end'] as int,
    json['text'] as String,
    [
      for (final word in (json['words'] as List?) ?? const [])
        ((word as List)[0] as int, word[1] as String),
    ],
  );

  final int start;
  final int end;
  final String text;

  /// Start time of each recognized word, when the recognizer gives them.
  final List<(int, String)> words;

  Map<String, Object> toJson() => {
    'start': start,
    'end': end,
    'text': text,
    if (words.isNotEmpty)
      'words': [
        for (final (t, w) in words) [t, w],
      ],
  };
}

/// A syllable in two forms used for comparison.
class Syllable {
  const Syllable(this.exact, this.loose);

  /// Lowercase base letters, each followed by its marks in a fixed order, so
  /// precomposed and decomposed input compare equal.
  final String exact;

  /// Base letters only: tones and vowel marks dropped, đ read as d.
  final String loose;

  @override
  String toString() => exact;
}

final _letter = RegExp(r'[\p{L}\p{N}]', unicode: true);
final _mark = RegExp(r'\p{M}', unicode: true);

/// Whether recognized [text] is too short to be a sung line. Phrases of one
/// or two syllables are mostly the model hearing words in an instrumental
/// intro or break ("Hứa", "Rồi"), which then showed and ran as lyrics before
/// anyone sang. In tools/eval (25 songs) 182 of 195 such phrases were not
/// lyrics, and dropping them made recognition slightly better overall.
bool tooShortToBeSung(String text) => syllables(text).length <= 2;

/// Splits [text] into syllables, ignoring case and punctuation. Vietnamese
/// writes one syllable per space-separated word.
List<Syllable> syllables(String text) {
  final result = <Syllable>[];
  final exact = StringBuffer();
  final loose = StringBuffer();
  var marks = <String>[];

  void endLetter() {
    if (marks.isEmpty) return;
    marks.sort();
    exact.writeAll(marks);
    marks = [];
  }

  void endWord() {
    endLetter();
    if (exact.isNotEmpty) {
      result.add(Syllable(exact.toString(), loose.toString()));
    }
    exact.clear();
    loose.clear();
  }

  for (final char in text.toLowerCase().split('')) {
    if (_mark.hasMatch(char)) {
      // A combining mark typed after its letter.
      if (exact.isNotEmpty) marks.add(char);
    } else if (_letter.hasMatch(char)) {
      endLetter();
      final parts = decompositions[char];
      final base = parts == null ? char : parts[0];
      if (parts != null) marks.addAll(parts.substring(1).split(''));
      exact.write(base);
      loose.write(base == 'đ' ? 'd' : base);
    } else {
      endWord();
    }
  }
  endWord();
  return result;
}

final _composed = {
  for (final entry in decompositions.entries) entry.value: entry.key,
};

/// [text] in lowercase with each letter and its marks written as one
/// precomposed character where one exists (like Unicode NFC). YouTube titles
/// often arrive decomposed, and some services match accents exactly.
String composeLowercase(String text) {
  final out = StringBuffer();
  var base = '';
  var marks = <String>[];

  void flush() {
    if (base.isEmpty) return;
    marks.sort();
    final key = base + marks.join();
    out.write(_composed[key] ?? key);
    base = '';
    marks = [];
  }

  for (final char in text.toLowerCase().split('')) {
    if (_mark.hasMatch(char) && base.isNotEmpty) {
      marks.add(char);
      continue;
    }
    flush();
    final parts = decompositions[char];
    if (parts == null) {
      base = char;
    } else {
      base = parts[0];
      marks = parts.substring(1).split('');
    }
  }
  flush();
  return out.toString();
}

/// [text] cut into one piece per syllable of [syllables], keeping case,
/// accents, punctuation and spaces, so the pieces join back into [text].
/// Each piece runs from its syllable's first letter to the next syllable's;
/// anything before the first syllable joins the first piece.
List<String> syllableSpans(String text) {
  final starts = <int>[];
  var inWord = false;
  final chars = text.split('');
  for (var i = 0; i < chars.length; i++) {
    final char = chars[i];
    if (_mark.hasMatch(char) && inWord) continue;
    final letter = _letter.hasMatch(char);
    if (letter && !inWord) starts.add(i);
    inWord = letter;
  }
  if (starts.isEmpty) return const [];
  starts[0] = 0;
  return [
    for (var k = 0; k < starts.length; k++)
      chars
          .sublist(starts[k], k + 1 < starts.length ? starts[k + 1] : null)
          .join(),
  ];
}

/// When each syllable of [line] starts, in ms: the recognizer's or the
/// alignment's word times when they match the text, otherwise spread evenly
/// over the line.
List<int> syllableStarts(TimedText line) {
  final count = syllableSpans(line.text).length;
  if (line.words.length == count) {
    return [
      for (final (time, _) in line.words) time.clamp(line.start, line.end),
    ];
  }
  final step = (line.end - line.start) / max(count, 1);
  return [for (var k = 0; k < count; k++) line.start + (step * k).round()];
}

/// Lyrics with times, and how much of them the recognition could confirm.
class AlignedLyrics {
  const AlignedLyrics(
    this.lines,
    this.matched, [
    this.lineMatched = const [],
    this.heardMatched = 0,
  ]);

  final List<TimedText> lines;

  /// For each line in [lines], the share of its syllables matched to a
  /// recognized one. Lines near 0 got their time by interpolation.
  final List<double> lineMatched;

  /// Share of recognized syllables matched to the lyrics. Lyrics missing
  /// part of the song score low here even when all their words match.
  final double heardMatched;

  /// Share of lyric syllables matched to a recognized one, 0 to 1. A low
  /// value means the lyrics probably belong to another song or version.
  final double matched;
}

/// Times typed into the words, as some LRCLIB entries have them
/// ("00:28.00 Lẻ loi nhìn người…"), at the start of a line.
final _typedTime = RegExp(
  r'^\s*(?:[\[(<]?\d{1,2}:\d{2}(?:[.:]\d{1,3})?[\])>]?\s*)+',
);

/// [line] without times typed in at its start.
String withoutTypedTime(String line) => line.replaceFirst(_typedTime, '');

// Section labels such as "[Điệp khúc]", "(Rap)" or "ĐK:" are not sung.
final _label = RegExp(r'^\s*[\[(].*[\])]\s*$');
final _heading = RegExp(r':\s*$');

/// The lines of pasted lyrics that are sung, trimmed. Some LRCLIB entries
/// append a translation after "^" ("Anh ơi anh à^Hey hey babe"); only the
/// part before it is sung. Times typed in at the start are dropped.
List<String> lyricLines(String text) => [
  for (final raw in text.split('\n'))
    for (final line in [withoutTypedTime(raw.split('^').first)])
      if (line.trim().isNotEmpty &&
          !_label.hasMatch(line) &&
          !(_heading.hasMatch(line) && syllables(line).length <= 3) &&
          syllables(line).isNotEmpty)
        line.trim(),
];

/// Typical length of a sung syllable, used where nothing was matched.
const _syllableMs = 300;

/// Score cost of jumping back to an earlier line, as when lyrics write a
/// chorus once but it is sung again, or a remix repeats it. In tools/eval,
/// with each chorus written once, jumps raised lines within 2 s from 50.7%
/// to 58.0% (remixes: 16.9% to 20.4%) and changed nothing when lyrics were
/// written out in full. Penalties 1 to 4 scored the same.
const defaultJumpPenalty = 2;

/// Extra cost of jumping ahead past lines, as when a remix cuts a verse.
/// Off by default: with recognition this error-prone, skipping ahead dropped
/// lines that were sung (lines within 2 s fell from 75% to 45-54%).
const defaultSkipPenalty = 1 << 20;

/// Assigns times to [lyrics] using [recognized] lines from speech
/// recognition. Within a recognized line, syllables are spread evenly.
///
/// Lines may be sung more than once or not at all, as remixes do: the
/// result lists each time a line is sung, in song order.
AlignedLyrics alignLyrics(
  List<TimedText> recognized,
  List<String> lyrics, {
  int jumpPenalty = defaultJumpPenalty,
  int skipPenalty = defaultSkipPenalty,
}) {
  // Recognized syllables with estimated start and end times.
  final heard = <Syllable>[];
  final heardStart = <int>[];
  final heardEnd = <int>[];
  void spread(List<Syllable> parts, int from, int to) {
    final step = (to - from) / max(parts.length, 1);
    for (var k = 0; k < parts.length; k++) {
      heard.add(parts[k]);
      heardStart.add(from + (step * k).round());
      heardEnd.add(from + (step * (k + 1)).round());
    }
  }

  for (final line in recognized) {
    if (line.words.isEmpty) {
      spread(syllables(line.text), line.start, line.end);
      continue;
    }
    // Word times from the recognizer: each word lasts until the next one.
    for (var w = 0; w < line.words.length; w++) {
      final (time, word) = line.words[w];
      final next = w + 1 < line.words.length ? line.words[w + 1].$1 : line.end;
      spread(syllables(word), time, max(next, time + 1));
    }
  }

  // Lyric syllables, remembering their line.
  final sung = <Syllable>[];
  final lineOf = <int>[];
  for (var i = 0; i < lyrics.length; i++) {
    for (final syllable in syllables(lyrics[i])) {
      sung.add(syllable);
      lineOf.add(i);
    }
  }
  if (sung.isEmpty) return const AlignedLyrics([], 0);

  // The syllables as performed: lyric index, matched recognized syllable or
  // -1, and which performance of a line it belongs to.
  final path = _align(heard, sung, lineOf, jumpPenalty, skipPenalty);
  final count = path.length;
  if (count == 0) return const AlignedLyrics([], 0);
  final start = List<int>.filled(count, 0);
  final end = List<int>.filled(count, 0);
  final anchors = <int>[];
  for (var k = 0; k < count; k++) {
    final h = path[k].heard;
    if (h < 0) continue;
    anchors.add(k);
    start[k] = heardStart[h];
    end[k] = heardEnd[h];
  }
  _interpolate(anchors, [for (final p in path) p.performance], start, end);

  final lines = <TimedText>[];
  final lineMatched = <double>[];
  var first = 0;
  while (first < count) {
    var last = first;
    while (last < count && path[last].performance == path[first].performance) {
      last++;
    }
    final text = lyrics[lineOf[path[first].sung]];
    final spans = syllableSpans(text);
    lines.add(
      TimedText(start[first], end[last - 1], text, [
        if (spans.length == last - first)
          for (var k = first; k < last; k++) (start[k], spans[k - first]),
      ]),
    );
    var matched = 0;
    for (var k = first; k < last; k++) {
      if (path[k].heard >= 0) matched++;
    }
    lineMatched.add(matched / (last - first));
    first = last;
  }
  return AlignedLyrics(
    _tidy(lines),
    anchors.length / count,
    lineMatched,
    anchors.length / max(heard.length, 1),
  );
}

class _Step {
  const _Step(this.sung, this.heard, this.performance);

  final int sung;
  final int heard;
  final int performance;
}

/// Aligns lyric syllables to recognized ones (Needleman-Wunsch). At the end
/// of any line the path may jump back to the start of any line for
/// [jumpPenalty], or ahead for [jumpPenalty] + [skipPenalty], so repeated
/// choruses and cut verses still align.
///
/// Two stages: until the lyrics have been sung through once, the path must
/// reach their end, so misheard lines are still shown. After that only
/// repeats are left, so the song may end after any line and recognition
/// between repeats (an instrumental drop, say) is free. Unmatched
/// recognition before the first lyric and after the last is free too, since
/// Whisper often adds text there.
List<_Step> _align(
  List<Syllable> heard,
  List<Syllable> sung,
  List<int> lineOf,
  int jumpPenalty,
  int skipPenalty,
) {
  const exactScore = 2, looseScore = 1, mismatch = -1, gap = -1;
  const unreachable = -1 << 30;
  final rows = heard.length + 1, cols = sung.length + 1, last = cols - 1;
  // Columns between two lines (and both ends): where a jump may start or land.
  final boundaries = [
    for (var j = 0; j < cols; j++)
      if (j == 0 || j == last || lineOf[j - 1] != lineOf[j]) j,
  ];
  final isBoundary = List<bool>.filled(cols, false);
  for (final b in boundaries) {
    isBoundary[b] = true;
  }
  final lines = boundaries.length;
  // Stage 0 cells come first, then stage 1: (stage * rows + i) * cols + j.
  final score = Int32List(2 * rows * cols);
  // 0 = diagonal, 1 = skip a recognized syllable, 2 = skip a lyric one,
  // 3 = jump from the boundary in jumpFrom, 4 = enter stage 1 by jumping
  // back from the end of the lyrics.
  final from = Uint8List(2 * rows * cols);
  final jumpFrom = Int32List(2 * rows * lines);
  int cell(int stage, int i, int j) => (stage * rows + i) * cols + j;

  int pair(Syllable a, Syllable b) => a.exact == b.exact
      ? exactScore
      : a.loose == b.loose
      ? looseScore
      : mismatch;

  void ordinaryMoves(int stage, int i) {
    for (var j = 0; j < cols; j++) {
      var best = unreachable, move = 0;
      if (i > 0 && j > 0) {
        best =
            score[cell(stage, i - 1, j - 1)] + pair(heard[i - 1], sung[j - 1]);
      }
      if (i > 0) {
        final free = stage == 0 ? j == 0 || j == last : isBoundary[j];
        final up = score[cell(stage, i - 1, j)] + (free ? 0 : gap);
        if (up > best) {
          best = up;
          move = 1;
        }
      }
      if (j > 0 && score[cell(stage, i, j - 1)] + gap > best) {
        best = score[cell(stage, i, j - 1)] + gap;
        move = 2;
      }
      if (stage == 0 && i == 0 && j == 0) best = 0;
      score[cell(stage, i, j)] = best;
      from[cell(stage, i, j)] = move;
    }
  }

  // Jumps between line boundaries: back from any later boundary, or ahead
  // from any earlier one at extra cost. Running maxima from each side keep
  // this linear in the number of lines. Then landed jumps carry on.
  void jumps(int stage, int i) {
    final row = cell(stage, i, 0);
    final before = Int32List(lines), after = Int32List(lines);
    for (var b = 1; b < lines; b++) {
      final best = before[b - 1];
      before[b] = score[row + boundaries[b - 1]] > score[row + boundaries[best]]
          ? b - 1
          : best;
    }
    after[lines - 1] = lines - 1;
    for (var b = lines - 2; b >= 0; b--) {
      final best = after[b + 1];
      after[b] = score[row + boundaries[b + 1]] > score[row + boundaries[best]]
          ? b + 1
          : best;
    }
    var changed = false;
    for (var b = 0; b < lines; b++) {
      final target = row + boundaries[b];
      var best = score[target], source = -1;
      if (b + 1 < lines) {
        final back = score[row + boundaries[after[b]]] - jumpPenalty;
        if (back > best) {
          best = back;
          source = after[b];
        }
      }
      if (b > 0) {
        final ahead =
            score[row + boundaries[before[b]]] - jumpPenalty - skipPenalty;
        if (ahead > best) {
          best = ahead;
          source = before[b];
        }
      }
      if (source >= 0) {
        score[target] = best;
        from[target] = 3;
        jumpFrom[(stage * rows + i) * lines + b] = boundaries[source];
        changed = true;
      }
    }
    if (changed) {
      for (var j = 1; j < cols; j++) {
        if (score[row + j - 1] + gap > score[row + j]) {
          score[row + j] = score[row + j - 1] + gap;
          from[row + j] = 2;
        }
      }
    }
  }

  for (var i = 0; i < rows; i++) {
    ordinaryMoves(0, i);
    jumps(0, i);
    ordinaryMoves(1, i);
    // Having reached the end of the lyrics, go back for a repeat.
    final end = score[cell(0, i, last)] - jumpPenalty;
    for (final b in boundaries) {
      if (b != last && end > score[cell(1, i, b)]) {
        score[cell(1, i, b)] = end;
        from[cell(1, i, b)] = 4;
      }
    }
    jumps(1, i);
  }

  // The song ends at the end of the lyrics, or after any line once they have
  // all been sung.
  var stage = 0, i = rows - 1, j = last;
  for (final b in boundaries) {
    if (score[cell(1, i, b)] > score[cell(stage, i, j)]) {
      stage = 1;
      j = b;
    }
  }

  // Walk back from the end, then number each performance of a line.
  final steps = <(int, int, bool)>[]; // lyric, heard or -1, jumped here
  var jumped = false;
  while (stage == 1 || i > 0 || j > 0) {
    switch (from[cell(stage, i, j)]) {
      case 0:
        final match = pair(heard[i - 1], sung[j - 1]) > 0 ? i - 1 : -1;
        steps.add((j - 1, match, jumped));
        jumped = false;
        i--;
        j--;
      case 1:
        i--;
      case 2:
        steps.add((j - 1, -1, jumped));
        jumped = false;
        j--;
      case 3:
        jumped = true;
        j = jumpFrom[(stage * rows + i) * lines + boundaries.indexOf(j)];
      default:
        jumped = true;
        stage = 0;
        j = last;
    }
  }
  final path = <_Step>[];
  var performance = -1;
  for (var k = steps.length - 1; k >= 0; k--) {
    final (lyric, match, _) = steps[k];
    // steps runs backwards, so steps[k + 1] came just before this one.
    final afterJump = k + 1 < steps.length && steps[k + 1].$3;
    if (path.isEmpty || afterJump || lineOf[lyric] != lineOf[path.last.sung]) {
      performance++;
    }
    path.add(_Step(lyric, match, performance));
  }
  return path;
}

/// Fills times of unmatched syllables from the matched ones around them.
/// Syllables that share a line with a match stay next to it at a singing
/// pace; only lines with no match at all are spread over the time between,
/// which may include an instrumental break.
void _interpolate(
  List<int> anchors,
  List<int> lineOf,
  List<int> start,
  List<int> end,
) {
  final count = start.length;
  if (anchors.isEmpty) {
    for (var j = 0; j < count; j++) {
      start[j] = j * _syllableMs;
      end[j] = start[j] + _syllableMs;
    }
    return;
  }
  // Before the first match and after the last, assume a steady pace.
  for (var j = anchors.first - 1; j >= 0; j--) {
    end[j] = start[j + 1];
    start[j] = max(0, end[j] - _syllableMs);
  }
  for (var j = anchors.last + 1; j < count; j++) {
    start[j] = end[j - 1];
    end[j] = start[j] + _syllableMs;
  }
  for (var a = 0; a + 1 < anchors.length; a++) {
    final left = anchors[a], right = anchors[a + 1];
    if (right - left == 1) continue;
    final from = end[left], to = max(end[left], start[right]);
    // Unmatched syllables finishing the left match's line, and starting the
    // right match's line.
    var tail = 0;
    while (left + tail + 1 < right && lineOf[left + tail + 1] == lineOf[left]) {
      tail++;
    }
    var head = 0;
    while (right - head - 1 > left + tail &&
        lineOf[right - head - 1] == lineOf[right]) {
      head++;
    }
    final middle = right - left - 1 - tail - head;
    final pace = (end[left] - start[left]).clamp(150, 600);
    if ((tail + head) * pace > to - from) {
      _spread(left + 1, right - 1, from, to, start, end);
      continue;
    }
    _spread(left + 1, left + tail, from, from + tail * pace, start, end);
    _spread(right - head, right - 1, to - head * pace, to, start, end);
    _spread(
      left + tail + 1,
      left + tail + middle,
      from + tail * pace,
      to - head * pace,
      start,
      end,
    );
  }
}

/// Spreads syllables [first]..[last] evenly over [from]..[to].
void _spread(
  int first,
  int last,
  int from,
  int to,
  List<int> start,
  List<int> end,
) {
  final n = last - first + 1;
  if (n <= 0) return;
  final step = (to - from) / n;
  for (var k = 0; k < n; k++) {
    start[first + k] = from + (step * k).round();
    end[first + k] = from + (step * (k + 1)).round();
  }
}

/// Keeps lines in order and ends each one before the next starts.
List<TimedText> _tidy(List<TimedText> lines) {
  final result = <TimedText>[];
  var previous = 0;
  for (var i = 0; i < lines.length; i++) {
    final begin = max(lines[i].start, previous);
    var finish = max(lines[i].end, begin + 500);
    if (i + 1 < lines.length) {
      finish = min(finish, max(lines[i + 1].start, begin));
    }
    result.add(
      TimedText(begin, max(finish, begin), lines[i].text, lines[i].words),
    );
    previous = begin;
  }
  return result;
}

final _lrcTag = RegExp(r'\[(\d+):(\d+(?:\.\d+)?)\]');

/// Lines of LRC synced lyrics ("[01:23.45] text") with their start times,
/// sorted by time. A line with several tags is listed at each time. Ends are
/// left equal to starts.
List<TimedText> parseLrc(String lrc) {
  final lines = <TimedText>[];
  for (final row in const LineSplitter().convert(lrc)) {
    final tags = _lrcTag.allMatches(row).toList();
    if (tags.isEmpty) continue;
    // Drop a translation appended after "^", as in lyricLines.
    final text = withoutTypedTime(row.substring(tags.last.end).split('^').first)
        .trim();
    if (syllables(text).isEmpty) continue;
    for (final tag in tags) {
      final ms = (int.parse(tag[1]!) * 60000 + double.parse(tag[2]!) * 1000)
          .round();
      lines.add(TimedText(ms, ms, text));
    }
  }
  lines.sort((a, b) => a.start.compareTo(b.start));
  return lines;
}

/// Synced lyrics checked against this recording.
class FittedLyrics {
  const FittedLyrics(this.lines, this.offset, [this.heard = const []]);

  final List<TimedText> lines;

  /// For each line, the share of its syllables heard in the recognition.
  final List<double> heard;

  /// How much later this recording runs than the synced lyrics, in ms.
  final int offset;
}

/// Uses [synced] lyrics (from LRCLIB, made for some recording) if they fit
/// this one. Aligning their words to [recognized] gives an independent time
/// for each line; if those agree with the synced times up to one constant
/// shift (a longer intro, say), the synced times are used, shifted. Returns
/// null when they disagree, which means another version or another song.
FittedLyrics? fitSyncedLyrics(
  List<TimedText> recognized,
  List<TimedText> synced, {
  int maxSpreadMs = 1000,
  int snapMs = 1200,
  double minAgreement = 0.6,
  double minLineMatch = 0.5,
  int minLines = 5,
}) {
  if (synced.isEmpty) return null;
  // One shown line per synced line, in order: no jumps.
  final aligned = alignLyrics(recognized, [
    for (final l in synced) l.text,
  ], jumpPenalty: 1 << 20);
  if (aligned.lines.length != synced.length) return null;
  // Only lines whose words were recognized carry an independent time;
  // the others were interpolated.
  final diffs = [
    for (var i = 0; i < synced.length; i++)
      if (aligned.lineMatched[i] >= minLineMatch)
        aligned.lines[i].start - synced[i].start,
  ];
  if (diffs.length < max(minLines, synced.length * 0.15)) return null;
  var offset = _median(diffs);
  final spread = _median([for (final d in diffs) (d - offset).abs()]);
  final agree =
      diffs.where((d) => (d - offset).abs() <= 2000).length / diffs.length;
  if (spread > maxSpreadMs || agree < minAgreement) return null;
  // A small shift is alignment noise, not a different intro: the synced
  // lyrics were most likely made for this very recording.
  if (offset.abs() <= snapMs) offset = 0;

  // Where each line starts here. Lines set in the intro, before anything
  // was sung, would run alone over the music, as when an entry put its
  // first line at 0:01, half a minute before singing: they move up to just
  // before the first line sung, as aligned lyrics are. Later stretches
  // with nothing heard are left alone: quiet singing, as in an outro, can
  // go unrecognized.
  final starts = [for (final l in synced) max(0, l.start + offset)];
  int lengthOf(int i) =>
      (aligned.lines[i].end - aligned.lines[i].start).clamp(1500, 6000);
  bool sung(int i) => recognized.any(
    (l) => l.start < starts[i] + lengthOf(i) + 1000 && l.end > starts[i] - 1000,
  );
  final firstSung = Iterable<int>.generate(synced.length)
      .firstWhere(sung, orElse: () => 0);
  for (var i = firstSung - 1; i >= 0; i--) {
    if (starts[i + 1] - starts[i] > lengthOf(i) + 3000) {
      starts[i] = max(0, starts[i + 1] - lengthOf(i));
    }
  }

  final lines = <TimedText>[];
  for (var i = 0; i < synced.length; i++) {
    final start = starts[i];
    final next = i + 1 < synced.length ? starts[i + 1] : start + 8000;
    // A line stays up about as long as it is sung, not through a break.
    final heard = aligned.lines[i];
    final sung = heard.end - heard.start;
    final end = min(
      start + sung.clamp(1500, max(1500, next - start)).toInt(),
      max(next, start + 1),
    );
    // Word times keep their place within the line, moved to its synced
    // start.
    lines.add(
      TimedText(start, end, synced[i].text, [
        for (final (time, word) in heard.words)
          ((start + time - heard.start).clamp(start, end), word),
      ]),
    );
  }
  return FittedLyrics(lines, offset, aligned.lineMatched);
}

int _median(List<int> values) {
  final sorted = [...values]..sort();
  return sorted[sorted.length ~/ 2];
}
