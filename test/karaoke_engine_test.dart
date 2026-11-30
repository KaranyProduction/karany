import 'dart:async';
import 'dart:io';
import 'dart:isolate';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:karaoke_anything/cancel.dart';
import 'package:karaoke_anything/karaoke_engine.dart';
import 'package:karaoke_anything/song_cache.dart';
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';
import 'package:plugin_platform_interface/plugin_platform_interface.dart';

class _FakePaths extends Fake
    with MockPlatformInterfaceMixin
    implements PathProviderPlatform {
  _FakePaths(this.root);
  final String root;
  @override
  Future<String?> getApplicationSupportPath() async => root;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const audio = MethodChannel('karaoke_anything/audio');
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  late Directory root;
  late List<MethodCall> calls;

  setUp(() {
    root = Directory.systemTemp.createTempSync('karaoke-test-');
    PathProviderPlatform.instance = _FakePaths(root.path);
    calls = [];
    messenger.setMockMethodCallHandler(audio, (call) async {
      calls.add(call);
      if (call.method == 'hash') return 'abc123';
      throw PlatformException(code: 'read_failed');
    });
  });

  tearDown(() {
    messenger.setMockMethodCallHandler(audio, null);
    root.deleteSync(recursive: true);
  });

  test('opens a cached song from the source hash without decoding', () async {
    final cached = Directory('${root.path}/${cachePrefix}abc123')..createSync();
    await writeSongMeta(cached, 'Mưa');
    // Leftovers from an older cache format and an interrupted run.
    Directory('${root.path}/karaoke-v2-old').createSync();
    Directory('${root.path}/song-123').createSync();

    // FFmpeg has no handler in tests, so decoding would throw here.
    final dir = await prepareSong('content://media/1', 'Mưa', (_) {});

    expect(dir.path, cached.path);
    expect(calls.single.method, 'hash');
    expect(calls.single.arguments, {'uri': 'content://media/1'});
    expect(Directory('${root.path}/karaoke-v2-old').existsSync(), isFalse);
    expect(Directory('${root.path}/song-123').existsSync(), isFalse);
  });

  test('reports a source that cannot be read', () async {
    messenger.setMockMethodCallHandler(audio, (call) async {
      throw PlatformException(code: 'read_failed');
    });
    await expectLater(
      prepareSong('content://media/1', 'Mưa', (_) {}),
      throwsA(
        isA<StateError>().having(
          (e) => e.message,
          'message',
          'Không đọc được file audio.',
        ),
      ),
    );
    // A failed run must not block the next one.
    messenger.setMockMethodCallHandler(audio, (call) async => 'abc123');
    Directory('${root.path}/${cachePrefix}abc123').createSync();
    await prepareSong('content://media/1', 'Mưa', (_) {});
  });

  test('a cancelled job stops before reading the file', () async {
    final token = CancelToken()..cancel();
    await expectLater(
      prepareSong('content://media/1', 'Mưa', (_) {}, cancel: token),
      throwsA(isA<CancelledException>()),
    );
    expect(calls, isEmpty);
  });

  test('the next song waits until the cancelled one stops', () async {
    final hashing = Completer<String>();
    final started = Completer<void>();
    final order = <String>[];
    messenger.setMockMethodCallHandler(audio, (call) async {
      final uri = (call.arguments as Map)['uri'] as String;
      order.add(uri);
      if (!started.isCompleted) started.complete();
      return uri.endsWith('1') ? hashing.future : 'abc123';
    });
    Directory('${root.path}/${cachePrefix}abc123').createSync();

    final first = CancelToken();
    final firstJob = prepareSong(
      'content://media/1',
      'A',
      (_) {},
      cancel: first,
    );
    final statuses = <String>[];
    final secondJob = prepareSong('content://media/2', 'B', statuses.add);
    await started.future;
    await Future<void>.delayed(const Duration(milliseconds: 50));
    expect(order, ['content://media/1']);
    expect(statuses, ['Đang chờ bài trước dừng…']);

    first.cancel();
    hashing.complete('not-cached');
    await expectLater(firstJob, throwsA(isA<CancelledException>()));
    expect((await secondJob).path, '${root.path}/${cachePrefix}abc123');
    expect(order, ['content://media/1', 'content://media/2']);
  });

  test('the notification cancel button stops the running song', () async {
    final hashing = Completer<String>();
    final started = Completer<void>();
    messenger.setMockMethodCallHandler(audio, (_) {
      started.complete();
      return hashing.future;
    });
    final token = CancelToken();
    final job = prepareSong('content://media/1', 'A', (_) {}, cancel: token);
    await started.future;

    const codec = StandardMethodCodec();
    await messenger.handlePlatformMessage(
      'karaoke_anything/processing',
      codec.encodeMethodCall(const MethodCall('cancel')),
      (_) {},
    );
    expect(token.isCancelled, isTrue);
    hashing.complete('not-cached');
    await expectLater(job, throwsA(isA<CancelledException>()));
  });

  test('a worker isolate sees the cancel flag while it is busy', () async {
    final token = CancelToken();
    final flag = token.flag;
    final worker = Isolate.run(() {
      // A synchronous loop, like the separation and recognition steps.
      final watch = Stopwatch()..start();
      while (!flag.isSet) {
        if (watch.elapsed > const Duration(seconds: 5)) return false;
      }
      return true;
    });
    await Future<void>.delayed(const Duration(milliseconds: 50));
    token.cancel();
    expect(await worker, isTrue);
  });

  group('YouTube', () {
    const youtube = MethodChannel('karaoke_anything/youtube');
    const link = 'https://youtu.be/abcDEF12345?si=x';
    late List<MethodCall> youtubeCalls;
    late Completer<String> download;

    setUp(() {
      youtubeCalls = [];
      download = Completer<String>();
      messenger.setMockMethodCallHandler(youtube, (call) async {
        youtubeCalls.add(call);
        return switch (call.method) {
          'id' => 'abcDEF12345',
          'download' => download.future,
          'cancel' => download.completeError(
            PlatformException(code: 'cancelled'),
          ),
          _ => null,
        };
      });
    });

    tearDown(() => messenger.setMockMethodCallHandler(youtube, null));

    test('opens a cached video without downloading', () async {
      final cached = Directory('${root.path}/${cachePrefix}yt-abcDEF12345')
        ..createSync();
      final dir = await prepareSong(link, 'Mưa', (_) {});
      expect(dir.path, cached.path);
      expect(youtubeCalls.map((c) => c.method), ['id']);
      // The file hash is only for local files.
      expect(calls, isEmpty);
    });

    test('downloads into the work folder and stops on cancel', () async {
      final token = CancelToken();
      final statuses = <String>[];
      final job = prepareSong(link, 'Mưa', statuses.add, cancel: token);
      while (youtubeCalls.length < 2) {
        await Future<void>.delayed(const Duration(milliseconds: 10));
      }
      final request = youtubeCalls.last;
      expect(request.method, 'download');
      final folder = (request.arguments as Map)['directory'] as String;
      expect(folder, startsWith('${root.path}/song-'));
      expect(statuses.last, 'Đang tải audio từ YouTube…');

      token.cancel();
      await expectLater(job, throwsA(isA<CancelledException>()));
      expect(youtubeCalls.last.method, 'cancel');
      expect(Directory(folder).existsSync(), isFalse);
    });

    test('shows why a video cannot be downloaded', () async {
      messenger.setMockMethodCallHandler(youtube, (call) async {
        if (call.method == 'id') return 'abcDEF12345';
        throw PlatformException(code: 'age_restricted');
      });
      await expectLater(
        prepareSong(link, 'Mưa', (_) {}),
        throwsA(
          isA<StateError>().having(
            (e) => e.message,
            'message',
            contains('giới hạn độ tuổi'),
          ),
        ),
      );
    });
  });
}
