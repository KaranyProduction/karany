import 'package:flutter_test/flutter_test.dart';
import 'package:karaoke_anything/song_queue.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final queue = SongQueue.instance;

  setUp(() {
    // Preparing ahead needs the app's native side; these tests check order.
    queue.prepareAhead = false;
    queue.clear();
  });

  QueueItem song(String title, [QueueKind kind = QueueKind.karaoke]) =>
      QueueItem(source: 'content://$title', title: title, kind: kind);

  test('adds to the end, or next to be sung first', () {
    queue.add(song('A'));
    queue.add(song('B'));
    queue.add(song('C'), next: true);
    expect(queue.items.map((i) => i.title), ['C', 'A', 'B']);
    expect(queue.takeNext()?.title, 'C');
    expect(queue.next?.title, 'A');
  });

  test('moves and removes songs', () {
    for (final title in ['A', 'B', 'C']) {
      queue.add(song(title));
    }
    queue.move(0, 2);
    expect(queue.items.map((i) => i.title), ['B', 'C', 'A']);
    queue.move(2, 0);
    expect(queue.items.map((i) => i.title), ['A', 'B', 'C']);
    queue.remove(queue.items[1].id);
    expect(queue.items.map((i) => i.title), ['A', 'C']);
    queue.clear();
    expect(queue.next, isNull);
    expect(queue.takeNext(), isNull);
  });

  test('karaoke videos are ready at once; other songs wait', () {
    final video = song('V', QueueKind.video);
    final karaoke = song('K');
    queue
      ..add(video)
      ..add(karaoke);
    expect(queue.isReady(video), isTrue);
    expect(queue.statusOf(video), 'Video karaoke, phát ngay');
    expect(queue.isReady(karaoke), isFalse);
    expect(queue.statusOf(karaoke), 'Chờ xử lý');
  });

  test('items survive a JSON round trip', () {
    final item = QueueItem(
      source: 'https://youtu.be/x',
      title: 'Thê Lương',
      artist: 'Phúc Chinh',
      kind: QueueKind.video,
    );
    final copy = QueueItem.fromJson(item.toJson());
    expect(
      [copy.id, copy.source, copy.title, copy.artist, copy.kind],
      [item.id, item.source, item.title, item.artist, item.kind],
    );
  });

  test('a singer is optional and remembered for next time', () {
    queue.add(song('A'));
    expect(queue.items.single.singer, '');
    queue.add(song('B').withSinger('  Minh '));
    expect(queue.items.last.singer, 'Minh');
    expect(queue.singers.first, 'Minh');

    final id = queue.items.first.id;
    queue.setSinger(id, 'Lan');
    expect(queue.items.first.singer, 'Lan');
    expect(queue.singers.take(2), ['Lan', 'Minh']);
    queue.setSinger(id, '');
    expect(queue.items.first.singer, '');
  });

  test('the singer survives a JSON round trip, and old items have none', () {
    final item = song('A').withSinger('Minh');
    expect(QueueItem.fromJson(item.toJson()).singer, 'Minh');
    expect(song('B').toJson().containsKey('singer'), isFalse);
  });
}
