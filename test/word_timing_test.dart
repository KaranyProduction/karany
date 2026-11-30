import 'package:flutter_test/flutter_test.dart';
import 'package:karaoke_anything/karaoke_line.dart';
import 'package:karaoke_anything/lyrics_align.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  group('syllableSpans', () {
    test('cuts a line into one piece per syllable that join back', () {
      const text = '"Anh ơi, anh à" (Điên-điên lắm)!';
      final spans = syllableSpans(text);
      expect(spans.join(), text);
      expect(spans.length, syllables(text).length);
      expect(spans, [
        '"Anh ',
        'ơi, ',
        'anh ',
        'à" (',
        'Điên-',
        'điên ',
        'lắm)!',
      ]);
    });

    test('keeps decomposed accents with their syllable', () {
      const text = 'Người lạ';
      expect(syllableSpans(text), ['Người ', 'lạ']);
    });

    test('is empty when nothing is sung', () {
      expect(syllableSpans('...'), isEmpty);
    });
  });

  group('syllableStarts', () {
    test('uses word times that match the text', () {
      const line = TimedText(1000, 3000, 'Xin chào bạn', [
        (1000, 'xin'),
        (1600, 'chào'),
        (2500, 'bạn'),
      ]);
      expect(syllableStarts(line), [1000, 1600, 2500]);
    });

    test('spreads syllables evenly without word times', () {
      expect(syllableStarts(const TimedText(1000, 4000, 'Xin chào bạn')), [
        1000,
        2000,
        3000,
      ]);
    });
  });

  test('aligned lyrics carry a time for every syllable', () {
    final recognized = [
      const TimedText(10000, 13000, 'một hai ba bốn', [
        (10000, 'một'),
        (10500, 'hai'),
        (11500, 'ba'),
        (12500, 'bốn'),
      ]),
    ];
    final line = alignLyrics(recognized, ['Một, hai, ba, bốn!']).lines.single;
    expect(line.words.map((w) => w.$1), [10000, 10500, 11500, 12500]);
    expect(line.words.map((w) => w.$2).join(), 'Một, hai, ba, bốn!');
  });

  testWidgets('the current line fills in as it is sung', (tester) async {
    var position = const Duration(milliseconds: 1500);
    const line = TimedText(1000, 3000, 'Xin chào bạn', [
      (1000, 'xin'),
      (1600, 'chào'),
      (2500, 'bạn'),
    ]);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: KaraokeLine(line: line, position: () => position),
        ),
      ),
    );
    // Only the syllable filling in ("Xin ", 1000 to 1600) needs a mask,
    // which costs the GPU a layer; the others are plain text.
    expect(find.byType(ShaderMask), findsOneWidget);
    expect(find.text('Xin '), findsOneWidget);
    position = const Duration(milliseconds: 1800);
    await tester.pump(const Duration(milliseconds: 16));
    expect(find.byType(ShaderMask), findsOneWidget, reason: '"chào" fills');
    position = const Duration(milliseconds: 2800);
    await tester.pump(const Duration(milliseconds: 16));
    expect(find.text('bạn'), findsOneWidget);
    expect(find.byType(ShaderMask), findsOneWidget, reason: '"bạn" fills');
  });
}
