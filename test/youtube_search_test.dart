import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:karaoke_anything/youtube_search_screen.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final searches = <String>[];

  setUp(() {
    searches.clear();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          const MethodChannel('karaoke_anything/youtube'),
          (call) async {
            if (call.method == 'search') {
              searches.add((call.arguments as Map)['query'] as String);
            }
            return {'items': <Object>[], 'more': false};
          },
        );
  });

  testWidgets('searches once the user stops typing for a second', (
    tester,
  ) async {
    await tester.pumpWidget(const MaterialApp(home: YoutubeSearchScreen()));
    final field = find.byType(TextField);
    await tester.enterText(field, 'the lu');
    await tester.pump(const Duration(milliseconds: 600));
    await tester.enterText(field, 'the luong');
    await tester.pump(const Duration(milliseconds: 600));
    expect(searches, isEmpty, reason: 'still typing');

    await tester.pump(const Duration(milliseconds: 500));
    expect(searches, ['the luong']);

    // A pause with the same text does not search again.
    await tester.enterText(field, 'the luong');
    await tester.pump(const Duration(seconds: 2));
    expect(searches, ['the luong']);
  });

  testWidgets('a pasted link waits for Enter', (tester) async {
    await tester.pumpWidget(const MaterialApp(home: YoutubeSearchScreen()));
    await tester.enterText(
      find.byType(TextField),
      'https://youtu.be/pjkTUeiGsNA',
    );
    await tester.pump(const Duration(seconds: 2));
    expect(searches, isEmpty);
  });

  testWidgets('the clear button empties the search', (tester) async {
    await tester.pumpWidget(const MaterialApp(home: YoutubeSearchScreen()));
    expect(find.byTooltip('Xóa'), findsNothing);
    await tester.enterText(find.byType(TextField), 'the luong');
    await tester.pump();
    await tester.tap(find.byTooltip('Xóa'));
    await tester.pump(const Duration(seconds: 2));
    expect(
      tester.widget<TextField>(find.byType(TextField)).controller!.text,
      isEmpty,
    );
    expect(searches, isEmpty, reason: 'cleared before the pause ended');
  });
}
