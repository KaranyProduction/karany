// Duets: which voice sings each line, so the app can leave one voice of the
// original singers in while the user sings the other.
//
// The separated vocal holds both singers, so they cannot be split apart;
// but duets mostly alternate lines, so the vocal can be muted in time, on
// the user's lines only. Voices are guessed from pitch (women usually sing
// well above men) and can be corrected line by line.
import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'dart:math';
import 'dart:typed_data';

import 'karaoke_engine.dart' show runFfmpeg;
import 'lyrics_align.dart';

/// Who sings a line in a duet.
enum Voice {
  /// The lower voice, usually the man.
  low,

  /// The higher voice, usually the woman.
  high,

  /// Both together.
  both;

  String get label => switch (this) {
    low => 'Nam',
    high => 'Nữ',
    both => 'Cả hai',
  };
}

/// Sample rate the vocal is analysed at: enough for singing pitch, and
/// four times less work than 16 kHz.
const _rate = 8000;

/// The pitch of [frame] in Hz by the YIN method, or null when it is quiet
/// or not voiced (breaths, rap consonants).
double? _pitch(Int16List pcm, int from, int length) {
  const lo = 70, hi = 500;
  final maxLag = _rate ~/ lo, minLag = _rate ~/ hi;
  final n = length - maxLag;
  if (n <= 0) return null;
  var mean = 0.0, power = 0.0;
  for (var i = 0; i < length; i++) {
    mean += pcm[from + i];
  }
  mean /= length;
  for (var i = 0; i < length; i++) {
    final x = pcm[from + i] - mean;
    power += x * x;
  }
  // About -34 dBFS: quieter frames are silence or leftover music.
  if (sqrt(power / length) < 650) return null;
  final d = Float64List(maxLag);
  for (var lag = 1; lag < maxLag; lag++) {
    var sum = 0.0;
    for (var i = 0; i < n; i++) {
      final diff = (pcm[from + i] - pcm[from + i + lag]).toDouble();
      sum += diff * diff;
    }
    d[lag] = sum;
  }
  var running = 0.0;
  final normalised = Float64List(maxLag)..[0] = 1;
  for (var lag = 1; lag < maxLag; lag++) {
    running += d[lag];
    normalised[lag] = running == 0 ? 1 : d[lag] * lag / running;
  }
  for (var lag = minLag; lag < maxLag - 1; lag++) {
    if (normalised[lag] < 0.15 &&
        normalised[lag] <= normalised[lag - 1] &&
        normalised[lag] <= normalised[lag + 1]) {
      return _rate / lag;
    }
  }
  return null;
}

/// The median pitch of each line in Hz, 0 when too little of it is voiced.
/// [pcm] is mono 8 kHz audio of the separated vocal.
List<double> linePitches(Int16List pcm, List<(int, int)> lines) {
  const frame = 512, hop = 400;
  return [
    for (final (start, end) in lines)
      () {
        final from = start * _rate ~/ 1000;
        final to = min(end * _rate ~/ 1000, pcm.length) - frame;
        final pitches = <double>[
          for (var i = max(from, 0); i < to; i += hop) ?_pitch(pcm, i, frame),
        ]..sort();
        return pitches.length < 4 ? 0.0 : pitches[pitches.length ~/ 2];
      }(),
  ];
}

/// Two voices must sit at least this far apart, in octaves, to be told
/// apart by pitch; a man and a woman are usually most of an octave apart.
const _minGap = 0.4;

/// Voices for lines with [pitches] (see [linePitches]): the lower or the
/// higher of two pitch groups. Lines with no pitch take the voice before
/// them. Null when the lines do not fall into two groups, as with one
/// singer or two of similar range.
List<Voice>? guessVoices(List<double> pitches) {
  final voiced = [
    for (final p in pitches)
      if (p > 0) log(p) / ln2,
  ];
  if (voiced.length < 2) return null;
  // Two-means on log pitch, starting from the extremes.
  var low = voiced.reduce(min), high = voiced.reduce(max);
  for (var round = 0; round < 20; round++) {
    final split = (low + high) / 2;
    final lows = voiced.where((p) => p < split).toList();
    final highs = voiced.where((p) => p >= split).toList();
    if (lows.isEmpty || highs.isEmpty) return null;
    low = lows.reduce((a, b) => a + b) / lows.length;
    high = highs.reduce((a, b) => a + b) / highs.length;
  }
  if (high - low < _minGap) return null;
  final split = (low + high) / 2;
  var last = Voice.low;
  return [
    for (final p in pitches)
      last = p <= 0
          ? last
          : log(p) / ln2 < split
          ? Voice.low
          : Voice.high,
  ];
}

/// Top-level so the closure sent to the isolate holds only its arguments.
Future<List<double>> _pitchesOf(String path, List<(int, int)> lines) =>
    Isolate.run(() {
      final bytes = File(path).readAsBytesSync();
      return linePitches(bytes.buffer.asInt16List(0, bytes.length ~/ 2), lines);
    });

/// Guesses the voice of each of [lines] of the processed song in [song]
/// from the pitch of its separated vocal. Null when the song does not
/// sound like two voices of different range.
Future<List<Voice>?> detectVoices(Directory song, List<TimedText> lines) async {
  final pcm = '${song.path}/duet-vocals.pcm';
  try {
    await runFfmpeg([
      '-i',
      '${song.path}/vocals.m4a',
      '-ac',
      '1',
      '-ar',
      '$_rate',
      '-f',
      's16le',
      pcm,
    ]);
    final pitches = await _pitchesOf(pcm, [
      for (final l in lines) (l.start, l.end),
    ]);
    return guessVoices(pitches);
  } finally {
    final file = File(pcm);
    if (await file.exists()) await file.delete();
  }
}

const _voicesFile = 'duet_voices.json';

/// Voices set or guessed earlier, by line start in ms.
Future<Map<int, Voice>> loadVoices(Directory song) async {
  try {
    final data = jsonDecode(
      await File('${song.path}/$_voicesFile').readAsString(),
    ) as Map;
    return {
      for (final MapEntry(:key, :value) in data.entries)
        int.parse(key as String): Voice.values.byName(value as String),
    };
  } on Object {
    return {};
  }
}

Future<void> saveVoices(Directory song, Map<int, Voice> voices) =>
    File('${song.path}/$_voicesFile').writeAsString(
      jsonEncode({
        for (final MapEntry(:key, :value) in voices.entries) '$key': value.name,
      }),
    );

/// When the original vocal is muted for someone singing [me]: their lines
/// and the ones sung together, a little wider so the singer's breath and
/// tail do not leak, merged where they touch. In ms.
List<(int, int)> mutedSpans(
  List<TimedText> lines,
  Voice Function(TimedText) voiceOf,
  Voice me,
) {
  const before = 200, after = 300;
  final spans = <(int, int)>[];
  for (final line in lines) {
    final voice = voiceOf(line);
    if (voice != me && voice != Voice.both) continue;
    final start = max(0, line.start - before), end = line.end + after;
    if (spans.isNotEmpty && start <= spans.last.$2) {
      spans[spans.length - 1] = (spans.last.$1, max(spans.last.$2, end));
    } else {
      spans.add((start, end));
    }
  }
  return spans;
}

/// The backing track with the original vocal kept outside [muted] (ms):
/// the other singer's lines. Built once per choice of voices and kept in
/// the song's folder; older mixes are removed. Returns its path.
Future<String> duetMix(Directory song, List<(int, int)> muted) async {
  final key = muted.map((s) => '${s.$1}-${s.$2}').join(',').hashCode;
  final name = 'duet-${key.toUnsigned(32).toRadixString(16)}.m4a';
  final out = File('${song.path}/$name');
  if (await out.exists()) return out.path;
  await for (final entity in song.list()) {
    final file = entity.path.split('/').last;
    if (file.startsWith('duet-') && file.endsWith('.m4a')) {
      await entity.delete();
    }
  }
  final gate = muted.isEmpty
      ? 'anull'
      : "volume=0:enable='${[for (final (a, b) in muted) 'between(t,${a / 1000},${b / 1000})'].join('+')}'";
  final partial = '${out.path}.part.m4a';
  await runFfmpeg([
    '-i',
    '${song.path}/music.m4a',
    '-i',
    '${song.path}/vocals.m4a',
    '-filter_complex',
    '[1:a]$gate[v];[0:a][v]amix=inputs=2:duration=first:normalize=0[m]',
    '-map',
    '[m]',
    '-c:a',
    'aac',
    '-b:a',
    '192k',
    partial,
  ]);
  await File(partial).rename(out.path);
  return out.path;
}
