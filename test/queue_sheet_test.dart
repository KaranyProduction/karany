import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:karaoke_anything/queue_screen.dart';
import 'package:karaoke_anything/song_queue.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final queue = SongQueue.instance;
  final song = QueueItem(source: 'content://song', title: 'Thê Lương');

  setUp(() {
    queue.prepareAhead = false;
    queue.clear();
  });

  Future<List<String>> tapSong(WidgetTester tester) async {
    final calls = <String>[];
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (context) => TextButton(
              onPressed: () => singOrQueue(
                context,
                song,
                whenIdle: () => calls.add('idle'),
                singNow: () => calls.add('now'),
              ),
              child: const Text('song'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('song'));
    await tester.pumpAndSettle();
    return calls;
  }

  testWidgets('with nothing queued, a song opens as before', (tester) async {
    expect(await tapSong(tester), ['idle']);
    expect(find.text('Hát ngay'), findsNothing);
  });

  testWidgets('with songs queued, it asks: now, next or later', (tester) async {
    queue.add(QueueItem(source: 'content://other', title: 'Other'));
    final calls = await tapSong(tester);
    expect(calls, isEmpty);
    expect(find.text('Hát ngay'), findsOneWidget);
    expect(find.text('Hát tiếp theo'), findsOneWidget);
    expect(find.text('Thêm vào hàng đợi'), findsOneWidget);

    await tester.tap(find.text('Hát tiếp theo'));
    await tester.pumpAndSettle();
    expect(queue.items.map((i) => i.title), ['Thê Lương', 'Other']);
  });
}
