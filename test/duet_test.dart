import 'dart:math';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:karaoke_anything/duet.dart';
import 'package:karaoke_anything/lyrics_align.dart';

/// [seconds] of a tone at [hz], 8 kHz.
List<int> tone(double hz, double seconds) => [
  for (var i = 0; i < (8000 * seconds).round(); i++)
    (8000 * sin(2 * pi * hz * i / 8000)).round(),
];

void main() {
  test('measures the pitch of each line', () {
    final pcm = Int16List.fromList([
      ...tone(130, 2),
      ...List.filled(8000, 0),
      ...tone(330, 2),
    ]);
    final pitches = linePitches(pcm, [(0, 2000), (2000, 3000), (3000, 5000)]);
    expect(pitches[0], closeTo(130, 4));
    expect(pitches[1], 0, reason: 'silence has no pitch');
    expect(pitches[2], closeTo(330, 8));
  });

  test('tells the two voices of a duet apart', () {
    // Median pitch per line of "Người Lạ Ơi" (Karik raps, Orange sings),
    // measured in tools/eval on the separated vocal.
    final pitches = <double>[
      116,
      131,
      123,
      151,
      190,
      0,
      364,
      333,
      333,
      356,
      154,
    ];
    final voices = guessVoices(pitches)!;
    expect(voices.take(5), everyElement(Voice.low));
    expect(voices[5], Voice.low, reason: 'no pitch: the voice before it');
    expect(voices.sublist(6, 10), everyElement(Voice.high));
    expect(voices[10], Voice.low);
  });

  test('one voice is not a duet', () {
    expect(guessVoices(<double>[220, 240, 260, 230, 250]), isNull);
    expect(guessVoices(<double>[0, 0, 200]), isNull);
  });

  test('mutes the vocal on the singer\'s and the shared lines only', () {
    final lines = [
      TimedText(1000, 3000, 'a'),
      TimedText(3100, 5000, 'b'),
      TimedText(6000, 8000, 'c'),
      TimedText(9000, 10000, 'd'),
    ];
    final voices = {
      1000: Voice.low,
      3100: Voice.low,
      6000: Voice.high,
      9000: Voice.both,
    };
    expect(mutedSpans(lines, (l) => voices[l.start]!, Voice.low), [
      (800, 5300),
      (8800, 10300),
    ]);
    expect(mutedSpans(lines, (l) => voices[l.start]!, Voice.high), [
      (5800, 8300),
      (8800, 10300),
    ]);
  });
}
