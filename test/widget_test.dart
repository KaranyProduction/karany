import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:karaoke_anything/main.dart';

void main() {
  testWidgets('Searches the library and opens the selected audio track', (
    tester,
  ) async {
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

    await tester.pumpWidget(const MyApp());
    await tester.pumpAndSettle();
    expect(find.text('Mưa'), findsOneWidget);
    expect(find.text('Nắng'), findsOneWidget);

    await tester.enterText(find.byType(TextField), 'nhạc a');
    await tester.pumpAndSettle();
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
  });
}
