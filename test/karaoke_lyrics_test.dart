import 'package:flutter_test/flutter_test.dart';
import 'package:karaoke_anything/karaoke_line.dart';
import 'package:karaoke_anything/lyrics_align.dart';
import 'package:material_ui/material_ui.dart';

const _lyrics = [
  TimedText(1000, 4000, 'Alpha one'),
  TimedText(4000, 7000, 'Bravo two'),
  TimedText(7000, 10000, 'Charlie three'),
  TimedText(16000, 19000, 'Delta four'),
];

Future<void> _show(WidgetTester tester, int ms) => tester.pumpWidget(
  MaterialApp(
    home: Scaffold(
      body: KaraokeLyrics(
        lyrics: _lyrics,
        ms: ms,
        position: () => Duration(milliseconds: ms),
        style: const TextStyle(fontSize: 26, height: 1.3),
      ),
    ),
  ),
);

void main() {
  testWidgets('the next line stays in place when singing moves to it', (
    tester,
  ) async {
    await _show(tester, 2000);
    expect(find.text('Alpha '), findsOneWidget);
    final next = tester.getCenter(find.text('Bravo '));
    expect(tester.getCenter(find.text('Alpha ')).dy, lessThan(next.dy));

    // Line two is sung now: it has not moved, and line one's place shows
    // line three.
    await _show(tester, 5000);
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text('Alpha '), findsNothing);
    expect(tester.getCenter(find.text('Bravo ')), next);
    expect(
      tester.getCenter(find.text('Charlie ')).dy,
      lessThan(next.dy),
      reason: 'line three takes the top place line one left',
    );
  });

  testWidgets('counts down before singing resumes after a break', (
    tester,
  ) async {
    // 6 s break before "Delta four"; 2.5 s left.
    await _show(tester, 13500);
    await tester.pump(const Duration(milliseconds: 300));
    final countdown = tester.widget<AnimatedOpacity>(
      find
          .ancestor(
            of: find.byType(Row),
            matching: find.byType(AnimatedOpacity),
          )
          .first,
    );
    expect(countdown.opacity, 1);
    // No countdown between lines that follow each other.
    await _show(tester, 2000);
    await tester.pump(const Duration(milliseconds: 300));
    expect(
      tester
          .widget<AnimatedOpacity>(
            find
                .ancestor(
                  of: find.byType(Row),
                  matching: find.byType(AnimatedOpacity),
                )
                .first,
          )
          .opacity,
      0,
    );
  });
}
