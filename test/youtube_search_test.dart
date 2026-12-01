import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:karaoke_anything/search_history.dart';
import 'package:karaoke_anything/youtube_search_screen.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final searches = <String>[];

  setUp(() {
    searches.clear();
    SearchHistory.instance.clear();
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

  testWidgets('recent searches show while the field is empty', (tester) async {
    await tester.pumpWidget(const MaterialApp(home: YoutubeSearchScreen()));
    final field = find.byType(TextField);
    await tester.enterText(field, 'tinh ta');
    await tester.pump(const Duration(milliseconds: 1100));
    await tester.enterText(field, 'tinh ta hai nga');
    await tester.pump(const Duration(milliseconds: 1100));
    await tester.tap(find.byTooltip('Xóa'));
    await tester.pump();

    // The half-typed search was replaced by the whole one.
    expect(find.text('Tìm gần đây'), findsOneWidget);
    expect(find.text('tinh ta hai nga'), findsOneWidget);
    expect(find.text('tinh ta'), findsNothing);

    // Tapping one searches it again.
    await tester.tap(find.text('tinh ta hai nga'));
    await tester.pump();
    expect(searches.last, 'tinh ta hai nga');
    await tester.pump(const Duration(seconds: 2));
  });

  group('addSearch', () {
    test('puts the newest first without duplicates', () {
      var history = <String>[];
      for (final q in ['lac troi', 'see tinh', 'Lạc Trôi', 'lac troi']) {
        history = addSearch(history, q);
      }
      expect(history, ['lac troi', 'Lạc Trôi', 'see tinh']);
    });

    test('replaces a half-typed search with the whole one', () {
      var history = addSearch(['see tinh'], 'tinh ta');
      history = addSearch(history, '  tinh ta   hai nga ');
      expect(history, ['tinh ta hai nga', 'see tinh']);
      // Deleting back to a shorter search replaces it too.
      expect(addSearch(history, 'tinh ta hai'), ['tinh ta hai', 'see tinh']);
    });

    test('keeps the latest few, and skips one letter', () {
      var history = <String>[];
      for (var i = 0; i < 20; i++) {
        history = addSearch(history, 'bai $i x');
      }
      expect(history, hasLength(searchHistoryLength));
      expect(history.first, 'bai 19 x');
      expect(addSearch(history, 'a'), history);
    });
  });

  testWidgets('a tap outside the field puts the keyboard away', (tester) async {
    await tester.pumpWidget(const MaterialApp(home: YoutubeSearchScreen()));
    final field = find.byType(TextField);
    bool focused() => tester
        .widget<EditableText>(find.byType(EditableText))
        .focusNode
        .hasFocus;
    await tester.tap(field);
    await tester.enterText(field, 'lac troi');
    await tester.pump();
    expect(focused(), isTrue);

    // The clear button is part of the field: the keyboard stays.
    await tester.tap(find.byTooltip('Xóa'));
    await tester.pump();
    expect(focused(), isTrue);

    await tester.tapAt(const Offset(200, 500));
    await tester.pump();
    expect(focused(), isFalse);
  });
}
