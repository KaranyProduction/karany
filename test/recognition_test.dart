import 'package:flutter_test/flutter_test.dart';
import 'package:karaoke_anything/karaoke_engine.dart';

void main() {
  test('sentenceCase writes Zipformer capitals as a sentence', () {
    expect(sentenceCase('XIN CHÀO VIỆT NAM'), 'Xin chào việt nam');
    expect(sentenceCase(''), '');
  });

  test('wordTimes joins word pieces and offsets them to song time', () {
    final words = wordTimes(
      ['▁XIN', '▁CH', 'ÀO', '▁VIỆT', '▁NAM'],
      [0.0, 0.32, 0.4, 0.68, 1.0],
      12000,
    );
    expect(words, [
      (12000, 'xin'),
      (12320, 'chào'),
      (12680, 'việt'),
      (13000, 'nam'),
    ]);
    expect(wordTimes(['▁A'], [], 0), isEmpty);
    // The Dart API gives tokens with a leading space instead of "▁".
    expect(wordTimes([' XIN', ' CH', 'ÀO'], [0.0, 0.3, 0.4], 0), [
      (0, 'xin'),
      (300, 'chào'),
    ]);
  });
}
