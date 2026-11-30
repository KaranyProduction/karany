// StreamAudioSource has been just_audio's way to play generated audio for
// years, still marked experimental. If an update changes it, only this
// file needs to follow.
// ignore_for_file: experimental_member_use
import 'dart:async';
import 'dart:io';
import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:just_audio/just_audio.dart';

import 'lyrics_align.dart';

/// Header of a 44.1 kHz 16-bit stereo WAV file holding [dataBytes] of PCM.
Uint8List wavHeader(int dataBytes) {
  final header = ByteData(44);
  void text(int at, String value) {
    for (var i = 0; i < value.length; i++) {
      header.setUint8(at + i, value.codeUnitAt(i));
    }
  }

  text(0, 'RIFF');
  header.setUint32(4, 36 + dataBytes, Endian.little);
  text(8, 'WAVE');
  text(12, 'fmt ');
  header.setUint32(16, 16, Endian.little);
  header.setUint16(20, 1, Endian.little); // PCM
  header.setUint16(22, 2, Endian.little);
  header.setUint32(24, 44100, Endian.little);
  header.setUint32(28, 44100 * 4, Endian.little);
  header.setUint16(32, 4, Endian.little);
  header.setUint16(34, 16, Endian.little);
  text(36, 'data');
  header.setUint32(40, dataBytes, Endian.little);
  return header.buffer.asUint8List();
}

/// A song that can be sung while it is still processed: the backing track
/// as far as it is separated, and the lyrics recognized so far.
///
/// The backing track is read from `music.pcm` while the separator writes it.
/// The file is opened once, so the data stays readable after processing
/// moves or deletes it; [dispose] releases it.
class LiveSong {
  LiveSong(String musicPath, this.pcmBytes)
    : totalMs = pcmBytes ~/ 4 * 1000 ~/ 44100,
      _file = File(musicPath).openSync();

  /// Length of the finished backing track.
  final int pcmBytes;
  final int totalMs;
  final RandomAccessFile _file;
  bool _closed = false;

  /// How far the backing track is ready, in ms.
  final readyMs = ValueNotifier(0);

  /// Lyrics recognized so far, in song order.
  final lines = ValueNotifier<List<TimedText>>(const []);

  /// True once singing can start without catching up with processing.
  final playable = ValueNotifier(false);

  /// Keeps this far ahead of the singer, in ms.
  static const margin = 3000;

  /// Whether playback from the start, beginning now, stays behind processing
  /// to the end: [readyMs] are done after [elapsedMs], and processing goes
  /// on at that rate.
  static bool canStart(int readyMs, int totalMs, int elapsedMs) {
    if (readyMs >= totalMs) return true;
    final rate = readyMs / max(elapsedMs, 1);
    final need = rate >= 1 ? margin : totalMs - rate * (totalMs - margin);
    return readyMs >= need;
  }

  /// Processing has reached [ms] of the song, [elapsedMs] after it started.
  void advance(int ms, int elapsedMs) {
    if (_closed) return;
    readyMs.value = min(ms, totalMs);
    if (!playable.value && canStart(readyMs.value, totalMs, elapsedMs)) {
      playable.value = true;
    }
  }

  void addLine(TimedText line) {
    if (!_closed) lines.value = [...lines.value, line];
  }

  /// The backing track to play, which waits at the processing edge.
  AudioSource get source => _LiveWav(this);

  int get wavLength => 44 + pcmBytes;

  /// Bytes [start] to [end] of the WAV file, waiting for the separator where
  /// it has not written them yet.
  Stream<List<int>> wavBytes(int start, int end) async* {
    final header = wavHeader(pcmBytes);
    var at = start;
    while (at < end) {
      if (_closed) {
        // Ending short of the promised length makes just_audio's proxy throw.
        // The player drops the connection when it stops, which cancels this.
        await Completer<void>().future;
      }
      if (at < header.length) {
        final stop = min(header.length, end);
        yield header.sublist(at, stop);
        at = stop;
        continue;
      }
      final written = header.length + _file.lengthSync();
      if (at >= written) {
        await Future<void>.delayed(const Duration(milliseconds: 100));
        continue;
      }
      final count = min(min(end, written) - at, 64 * 1024);
      _file.setPositionSync(at - header.length);
      yield _file.readSync(count);
      at += count;
    }
  }

  void dispose() {
    if (_closed) return;
    _closed = true;
    _file.closeSync();
  }
}

class _LiveWav extends StreamAudioSource {
  _LiveWav(this.song);

  final LiveSong song;

  @override
  Future<StreamAudioResponse> request([int? start, int? end]) async {
    final from = start ?? 0;
    final to = end ?? song.wavLength;
    return StreamAudioResponse(
      sourceLength: song.wavLength,
      contentLength: to - from,
      offset: from,
      contentType: 'audio/wav',
      stream: song.wavBytes(from, to),
    );
  }
}
