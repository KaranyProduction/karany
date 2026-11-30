import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:karaoke_anything/live_song.dart';

void main() {
  late Directory dir;

  setUp(() => dir = Directory.systemTemp.createTempSync('live-'));
  tearDown(() => dir.deleteSync(recursive: true));

  test('writes a 44.1 kHz stereo 16-bit WAV header', () {
    final header = ByteData.sublistView(wavHeader(1000));
    expect(String.fromCharCodes(wavHeader(1000).sublist(0, 4)), 'RIFF');
    expect(header.getUint32(4, Endian.little), 1036);
    expect(header.getUint16(22, Endian.little), 2);
    expect(header.getUint32(24, Endian.little), 44100);
    expect(header.getUint16(34, Endian.little), 16);
    expect(header.getUint32(40, Endian.little), 1000);
  });

  test('starts at once when processing outruns playback', () {
    // 20 s ready after 4 s: five times faster than playback.
    expect(LiveSong.canStart(20000, 180000, 4000), isTrue);
    expect(LiveSong.canStart(2000, 180000, 400), isFalse);
  });

  test('waits on slow phones until playback cannot catch up', () {
    // Half as fast as playback: half the song must be ready first.
    expect(LiveSong.canStart(80000, 180000, 160000), isFalse);
    expect(LiveSong.canStart(92000, 180000, 184000), isTrue);
    expect(LiveSong.canStart(180000, 180000, 900000), isTrue);
  });

  test('serves the track as the separator writes it', () async {
    final pcm = File('${dir.path}/music.pcm')..createSync();
    final song = LiveSong(pcm.path, 8);
    addTearDown(song.dispose);
    final received = <int>[];
    final done = song.wavBytes(0, song.wavLength).listen(received.addAll);
    pcm.writeAsBytesSync([1, 2, 3, 4]);
    await Future<void>.delayed(const Duration(milliseconds: 300));
    expect(received.length, 48, reason: 'header and the first frame');
    pcm.writeAsBytesSync([5, 6, 7, 8], mode: FileMode.append);
    await done.asFuture<void>();
    expect(received.sublist(44), [1, 2, 3, 4, 5, 6, 7, 8]);
  });

  test('serves ranges and keeps reading after the file is deleted', () async {
    final pcm = File('${dir.path}/music.pcm')
      ..writeAsBytesSync(List.generate(16, (i) => i));
    final song = LiveSong(pcm.path, 16);
    addTearDown(song.dispose);
    pcm.deleteSync();
    final bytes = await song.wavBytes(50, 60).expand((b) => b).toList();
    expect(bytes, List.generate(10, (i) => i + 6));
  });

  test('marks the song playable as processing advances', () {
    final pcm = File('${dir.path}/music.pcm')..createSync();
    // 10 s of audio.
    final song = LiveSong(pcm.path, 441000 * 4);
    addTearDown(song.dispose);
    expect(song.totalMs, 10000);
    song.advance(1000, 5000);
    expect(song.playable.value, isFalse);
    song.advance(10000, 6000);
    expect(song.playable.value, isTrue);
    expect(song.readyMs.value, 10000);
  });

  test(
    'holds the connection open after dispose instead of ending short',
    () async {
      final pcm = File('${dir.path}/music.pcm')..createSync();
      final song = LiveSong(pcm.path, 8);
      var ended = false;
      final listening = song
          .wavBytes(0, song.wavLength)
          .listen((_) {}, onDone: () => ended = true);
      await Future<void>.delayed(const Duration(milliseconds: 150));
      song.dispose();
      await Future<void>.delayed(const Duration(milliseconds: 300));
      expect(ended, isFalse);
      unawaited(listening.cancel());
    },
  );
}
