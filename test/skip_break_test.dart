import 'package:flutter_test/flutter_test.dart';
import 'package:karaoke_anything/karaoke_line.dart';
import 'package:karaoke_anything/lyrics_align.dart';

void main() {
  final lines = [
    TimedText(20000, 24000, 'a'),
    TimedText(25000, 29000, 'b'),
    TimedText(45000, 49000, 'c'),
    TimedText(51000, 54000, 'd'),
  ];

  test('skips the intro to just before the first line', () {
    expect(skipTarget(lines, 0), (target: 17000, intro: true));
    expect(skipTarget(lines, 10000), (target: 17000, intro: true));
    // Too close to the line: the countdown takes over.
    expect(skipTarget(lines, 15000), isNull);
  });

  test('skips a long break between verses', () {
    expect(skipTarget(lines, 30000), (target: 42000, intro: false));
    // Short gaps and lines being sung are left alone.
    expect(skipTarget(lines, 24500), isNull);
    expect(skipTarget(lines, 49500), isNull);
    expect(skipTarget(lines, 22000), isNull);
  });

  test('nothing to skip after the last line', () {
    expect(skipTarget(lines, 60000), isNull);
  });
}
