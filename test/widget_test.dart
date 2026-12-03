import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:karaoke_anything/main.dart';

void main() {
  testWidgets(
    'Searches the device from the search and opens the selected track',
    (tester) async {
      const channel = MethodChannel('karaoke_anything/audio');
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      final calls = <MethodCall>[];
      messenger.setMockMethodCallHandler(channel, (call) async {
        calls.add(call);
        if (call.method == 'scan') {
          return [
            {
              'uri': 'content://media/external/audio/media/1',
              'title': 'Mưa',
              'artist': 'Ban nhạc A',
              'duration': 120000,
            },
            {
              'uri': 'content://media/external/audio/media/2',
              'title': 'Nắng',
              'artist': 'Ban nhạc B',
              'duration': 150000,
            },
          ];
        }
        return null;
      });
      addTearDown(() => messenger.setMockMethodCallHandler(channel, null));

      await tester.pumpWidget(const MyApp(openStartScreen: false));
      await tester.pumpAndSettle();
      expect(find.text('Mưa'), findsOneWidget);
      expect(find.text('Nắng'), findsOneWidget);

      // The search opens on its own screen, YouTube first; the device's
      // songs are one tap away.
      await tester.tap(find.byType(TextField), warnIfMissed: false);
      // The clipboard is asked for a link first, for at most half a second.
      await tester.pump(const Duration(seconds: 1));
      await tester.pumpAndSettle();
      await tester.tap(find.textContaining('Trong máy'));
      await tester.pumpAndSettle();
      expect(find.text('Trong máy · 2'), findsOneWidget);
      await tester.enterText(find.byType(TextField), 'nhạc a');
      await tester.pumpAndSettle();
      expect(find.text('Trong máy · 1'), findsOneWidget);
      expect(find.text('Nắng'), findsNothing);

      await tester.tap(find.text('Mưa'));
      await tester.pumpAndSettle();
      expect(find.text('Chuẩn bị karaoke'), findsOneWidget);

      await tester.tap(find.text('Nghe thử bản gốc'));
      await tester.pumpAndSettle();
      expect(calls.last.method, 'preview');
      expect(calls.last.arguments, {
        'uri': 'content://media/external/audio/media/1',
      });
    },
  );

  test('finds Vietnamese typed without its marks', () {
    expect(
      foldVietnamese('Lạc Trôi – Sơn Tùng ĐỨC'),
      'lac troi – son tung duc',
    );
    final track = AudioTrack({
      'uri': 'content://x/1',
      'title': 'Lạc Trôi',
      'artist': 'Sơn Tùng M-TP',
      'duration': 1000,
    });
    expect(track.matches('lac troi'), isTrue);
    expect(track.matches('son tung'), isTrue);
    expect(track.matches('nắng'), isFalse);
  });
}
