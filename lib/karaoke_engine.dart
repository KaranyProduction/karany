import 'dart:async';
import 'dart:convert';
import 'dart:ffi';
import 'dart:io';
import 'dart:isolate';
import 'dart:math';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:ffi/ffi.dart';
import 'package:flutter/services.dart';
import 'package:ffmpeg_kit_flutter_new_audio/ffmpeg_kit.dart';
import 'package:ffmpeg_kit_flutter_new_audio/ffmpeg_kit_config.dart';
import 'package:ffmpeg_kit_flutter_new_audio/return_code.dart';
import 'package:sherpa_onnx/sherpa_onnx.dart' as sherpa;

import 'cancel.dart';
import 'live_song.dart';
import 'models.dart';
import 'lyrics_align.dart';
import 'separator.dart';
import 'song_cache.dart';
import 'youtube.dart';

/// Below this mean token log-probability, the Vietnamese recognizer is
/// unsure and the song may be English. In tools/eval, Vietnamese songs
/// scored -0.15 to -0.61 (most above -0.45), English songs -0.64 to -0.86.
const _unsureVietnamese = -0.45;

/// English wins if its confidence is at most this much below Vietnamese.
/// In tools/eval the English-minus-Vietnamese difference was -0.01 to
/// +0.39 on English songs and -0.47 to -0.10 on Vietnamese: 25 of 25 right.
const _englishMargin = -0.05;

Future<void> _models(
  Directory dir,
  List<ModelFile> assets,
  void Function(String) status,
  CancelToken cancel,
) async {
  await dir.create(recursive: true);
  // Free the space of models this version no longer uses (Whisper base,
  // 160 MB, or a UVR model from a test build).
  final known = {for (final asset in allModels) asset.name};
  await for (final entity in dir.list()) {
    final name = entity.path.split('/').last;
    if (entity is File && !known.contains(name) && !name.endsWith('.part')) {
      await entity.delete();
    }
  }
  final client = HttpClient()..connectionTimeout = const Duration(seconds: 30);
  final unlisten = cancel.onCancel(() => client.close(force: true));
  try {
    for (final asset in assets) {
      cancel.check();
      final file = File('${dir.path}/${asset.name}');
      if (await file.exists()) continue;
      status('Đang tải ${asset.name}…');
      // Our copy first, then the original host; both must match the checksum.
      Object? failure;
      for (final source in asset.sources) {
        try {
          await _download(client, source, file, asset.sha256);
          failure = null;
          break;
        } on CancelledException {
          rethrow;
        } on Object catch (error) {
          cancel.check();
          failure = error;
        }
      }
      if (failure != null) {
        throw failure is StateError
            ? failure
            : StateError(
                'Không tải được ${asset.name}. Kiểm tra kết nối mạng.',
              );
      }
    }
  } on Object {
    // Closing the client on cancel surfaces as a socket error.
    cancel.check();
    rethrow;
  } finally {
    unlisten();
    client.close(force: true);
  }
}

/// Downloads [source] to [file], keeping it only if its SHA-256 is
/// [checksum].
Future<void> _download(
  HttpClient client,
  Uri source,
  File file,
  String checksum,
) async {
  final name = file.path.split('/').last;
  final tmp = File('${file.path}.part');
  final response = await (await client.getUrl(source)).close();
  if (response.statusCode != 200) {
    await response.drain<void>();
    throw StateError('Tải $name thất bại (HTTP ${response.statusCode}).');
  }
  await response.timeout(const Duration(seconds: 60)).pipe(tmp.openWrite());
  if ((await sha256.bind(tmp.openRead()).first).toString() != checksum) {
    await tmp.delete();
    throw StateError('Checksum của $name không khớp.');
  }
  await tmp.rename(file.path);
}

Future<void> _convert(List<String> args, CancelToken cancel) async {
  cancel.check();
  final done = Completer<void>();
  final session = await FFmpegKit.executeWithArgumentsAsync([
    '-y',
    '-loglevel',
    'error',
    ...args,
  ], (_) => done.complete());
  final unlisten = cancel.onCancel(
    () => FFmpegKit.cancel(session.getSessionId()).ignore(),
  );
  try {
    await done.future;
  } finally {
    unlisten();
  }
  cancel.check();
  if (!ReturnCode.isSuccess(await session.getReturnCode())) {
    throw StateError(
      'Không chuyển đổi được audio. Kiểm tra file và dung lượng trống.',
    );
  }
}

/// Runs FFmpeg with [args] for work outside processing, such as duet mixes.
Future<void> runFfmpeg(List<String> args, [CancelToken? cancel]) =>
    _convert(args, cancel ?? CancelToken());

/// "XIN CHÀO VIỆT NAM" (Zipformer writes capitals) as "Xin chào việt nam".
String sentenceCase(String text) {
  final lower = text.toLowerCase();
  return lower.isEmpty ? lower : lower[0].toUpperCase() + lower.substring(1);
}

/// Word start times in ms from a transducer's tokens, where "▁" (or a
/// space, as the Dart API returns them) begins a word and [timestamps] are
/// seconds from [startMs].
List<(int, String)> wordTimes(
  List<String> tokens,
  List<double> timestamps,
  int startMs,
) {
  if (tokens.length != timestamps.length) return const [];
  final words = <(int, String)>[];
  for (var i = 0; i < tokens.length; i++) {
    final token = tokens[i];
    final piece = token.replaceAll(RegExp('[▁ ]'), '').toLowerCase();
    if (token.startsWith(RegExp('[▁ ]')) || words.isEmpty) {
      words.add((startMs + (timestamps[i] * 1000).round(), piece));
    } else {
      final (time, word) = words.removeLast();
      words.add((time, word + piece));
    }
  }
  return [
    for (final w in words)
      if (w.$2.isNotEmpty) w,
  ];
}

/// The recognizer's full result as JSON: the Dart API leaves out the token
/// log-probabilities ("ys_log_probs") that tell how sure it was.
Map<String, Object?> _resultJson(sherpa.OfflineStream stream) {
  final lib = DynamicLibrary.open('libsherpa-onnx-c-api.so');
  final get = lib
      .lookupFunction<
        Pointer<Utf8> Function(Pointer<Void>),
        Pointer<Utf8> Function(Pointer<Void>)
      >('SherpaOnnxGetOfflineStreamResultAsJson');
  final free = lib
      .lookupFunction<
        Void Function(Pointer<Utf8>),
        void Function(Pointer<Utf8>)
      >('SherpaOnnxDestroyOfflineStreamResultJson');
  final json = get(Pointer<Void>.fromAddress(stream.ptr.address));
  try {
    return jsonDecode(json.toDartString()) as Map<String, Object?>;
  } finally {
    free(json);
  }
}

/// Recognizes the lyrics in `asr.pcm`, cut on pauses in the separated
/// vocal `vocals.pcm`, with the [language] model ("vi" or "en") in
/// [models]. Writes `lyrics-<language>.json` and, in
/// `confidence-<language>.txt`, the mean token log-probability weighted by
/// words (-10 if nothing was heard).
///
/// Runs while the separator still writes `vocals.pcm` ([vocalBytes] long
/// when done): it waits for the vocal it needs until [separated] is set.
/// [send] gets the finished fraction and each line, as JSON, once heard.
void _lyrics(
  String models,
  String dir,
  CancelFlag cancel,
  void Function(Object?) send,
  String language,
  int vocalBytes,
  CancelFlag separated,
) {
  sherpa.initBindings();
  final english = language == 'en';
  final folder = english ? '$models/en' : models;
  final recognizer = sherpa.OfflineRecognizer(
    sherpa.OfflineRecognizerConfig(
      model: sherpa.OfflineModelConfig(
        tokens: '$folder/tokens.txt',
        numThreads: 2,
        transducer: english
            ? sherpa.OfflineTransducerModelConfig(
                encoder: '$folder/encoder-epoch-99-avg-1.int8.onnx',
                decoder: '$folder/decoder-epoch-99-avg-1.onnx',
                joiner: '$folder/joiner-epoch-99-avg-1.int8.onnx',
              )
            : sherpa.OfflineTransducerModelConfig(
                encoder: '$folder/encoder.int8.onnx',
                decoder: '$folder/decoder.onnx',
                joiner: '$folder/joiner.int8.onnx',
              ),
      ),
    ),
  );
  var sure = 0.0, words = 0;
  // The recognizer hears the full mix, which tools/eval measured as at least
  // as accurate as the separated vocal. Pauses are found on the vocal, where breaths
  // between lines are quiet, so phrases follow the lyric lines.
  final input = File('$dir/asr.pcm').openSync();
  final vocals = File('$dir/vocals.pcm').openSync();
  final total = input.lengthSync() ~/ 2;
  final lines = <Map<String, Object>>[];
  try {
    // Keep sample offsets in song time.
    final phrase = <double>[];
    var offset = 0, start = 0, silent = 0;
    void decode() {
      final length = phrase.length - silent;
      if (length >= 3200) {
        final stream = recognizer.createStream();
        try {
          stream.acceptWaveform(
            samples: Float32List.fromList(phrase.sublist(0, length)),
            sampleRate: 16000,
          );
          recognizer.decode(stream);
          final result = _resultJson(stream);
          final text = sentenceCase((result['text'] as String? ?? '').trim());
          if (!tooShortToBeSung(text)) {
            final tokens = [
              for (final t in result['tokens'] as List? ?? const []) '$t',
            ];
            final times = [
              for (final t in result['timestamps'] as List? ?? const [])
                (t as num).toDouble(),
            ];
            final probs = [
              for (final p in result['ys_log_probs'] as List? ?? const [])
                (p as num).toDouble(),
            ];
            if (probs.isNotEmpty) {
              final count = text.split(' ').length;
              sure += probs.reduce((a, b) => a + b) / probs.length * count;
              words += count;
            }
            final line = TimedText(
              start ~/ 16,
              (start + length) ~/ 16,
              text,
              wordTimes(tokens, times, start ~/ 16),
            ).toJson();
            lines.add(line);
            send(line);
          }
        } finally {
          stream.free();
        }
      }
      phrase.clear();
      silent = 0;
    }

    while (true) {
      cancel.check();
      final bytes = input.readSync(1600);
      if (bytes.isEmpty) break;
      final samples = bytes.buffer.asInt16List(
        bytes.offsetInBytes,
        bytes.length ~/ 2,
      );
      // The same 50 ms of the vocal, 44.1 kHz stereo, as mono. In tools/eval
      // this marks quiet as the 16 kHz copy did in over 99% of frames.
      final from = offset * 44100 ~/ 16000;
      final to = (offset + samples.length) * 44100 ~/ 16000;
      while (vocals.lengthSync() < min(to * 4, vocalBytes) &&
          !separated.isSet) {
        cancel.check();
        sleep(const Duration(milliseconds: 50));
      }
      vocals.setPositionSync(from * 4);
      final vocal = vocals.readSync((to - from) * 4);
      final probe = vocal.buffer.asInt16List(
        vocal.offsetInBytes,
        vocal.length ~/ 2,
      );
      final frames = probe.length ~/ 2;
      double power = 0;
      for (var i = 0; i < frames; i++) {
        final mono = (probe[2 * i] + probe[2 * i + 1]) / 2;
        power += mono * mono;
      }
      final quiet = frames == 0 || sqrt(power / frames) < 150;
      if (!quiet || phrase.isNotEmpty) {
        if (phrase.isEmpty) start = offset;
        for (final x in samples) {
          phrase.add(x / 32768);
        }
        silent = quiet ? silent + samples.length : 0;
        if (silent >= 4800 || phrase.length >= 128000) {
          decode();
          send(offset / total);
        }
      }
      offset += samples.length;
    }
    decode();
    File('$dir/lyrics-$language.json').writeAsStringSync(jsonEncode(lines));
    File('$dir/confidence-$language.txt')
        .writeAsStringSync('${words == 0 ? -10 : sure / words}');
  } finally {
    input.closeSync();
    vocals.closeSync();
    recognizer.free();
  }
}

const _audio = MethodChannel('karaoke_anything/audio');

// Screens that keep the screen on. When one replaces another, the new one
// asks before the old one lets go, so a count keeps the flag set.
var _screenOnHolders = 0;

/// Keeps the screen from dimming and locking while at least one caller has
/// asked [on] and not yet released it with `false`, for singing along
/// without touching the phone. Errors (as in widget tests) are ignored.
Future<void> keepScreenOn(bool on) async {
  final before = _screenOnHolders;
  _screenOnHolders = max(0, _screenOnHolders + (on ? 1 : -1));
  if ((before == 0) == (_screenOnHolders == 0)) return;
  try {
    await _audio.invokeMethod<void>('keepScreenOn', _screenOnHolders > 0);
  } on Object {
    // Only a convenience.
  }
}

Future<String> _sourceHash(String source) async {
  try {
    final hash = await _audio.invokeMethod<String>('hash', {'uri': source});
    if (hash != null) return hash;
  } on PlatformException {
    // Reported below.
  }
  throw StateError('Không đọc được file audio.');
}

/// Keeps processing alive in the background and shows progress with a
/// cancel button in a notification. The service sends `cancel` back here.
const _service = MethodChannel('karaoke_anything/processing');

/// The song being processed is now being sung: the media notification
/// shows its status and keeps the app running from here on, so the
/// processing notification goes. Later updates of it do nothing once it is
/// gone; processing itself goes on.
Future<void> hideProcessingNotification() => _notify('stop');

Future<void> _notify(String method, [String? status]) async {
  try {
    await _service.invokeMethod<void>(method, {'status': status});
  } on Object {
    // Processing still works without the notification, e.g. in tests.
  }
}

/// Work for an isolate; [send] passes progress (a double from 0 to 1) and
/// other messages back.
typedef _Work = void Function(void Function(Object?) send);

// Closures sent to an isolate carry the variables of the function that made
// them. These helpers are top-level so each closure holds only sendable data.
_Work _separation(String models, String dir, CancelFlag cancel) =>
    (progress) => separate(models, dir, cancel, progress);

_Work _recognition(
  String models,
  String dir,
  CancelFlag cancel,
  String language,
  int vocalBytes,
  CancelFlag separated,
) =>
    (send) =>
        _lyrics(models, dir, cancel, send, language, vocalBytes, separated);

Future<void> _spawn(_Work work, SendPort send) =>
    Isolate.run(() => work(send.send));

/// Runs [work] in a new isolate and forwards its progress, 0 to 1, and its
/// other messages to [onMessage].
Future<void> _inIsolate(
  _Work work,
  void Function(double) onProgress, [
  void Function(Object?)? onMessage,
]) async {
  final port = ReceivePort();
  port.listen((message) {
    if (message is double) {
      onProgress(message);
    } else {
      onMessage?.call(message);
    }
  });
  try {
    await _spawn(work, port.sendPort);
  } finally {
    // Drops progress that arrives after the step finished.
    port.close();
  }
}

String _percent(String label, double fraction) =>
    '$label ${(fraction * 100).floor()}%';

/// The job that is running or waiting. Songs are processed one at a time.
Future<void> _queue = Future.value();
CancelToken? _current;
var _listening = false;

Future<double> _confidence(String dir, String language) async =>
    double.parse(await File('$dir/confidence-$language.txt').readAsString());

/// Bitrate of the stored stems. AAC at this rate keeps the backing track
/// transparent while using about 1.4 MB per minute instead of 10.6 MB.
const _bitrate = '192k';

/// Prepares the karaoke files for [source] and returns their folder.
/// [cancel] stops the work; the returned future then throws
/// [CancelledException]. A new song waits until the previous one stops.
///
/// When the song has to be processed, [onLive] gets it as a [LiveSong]
/// before separation starts, to sing while the rest is processed. The
/// caller disposes it.
Future<Directory> prepareSong(
  String source,
  String title,
  void Function(String) status, {
  CancelToken? cancel,
  void Function(LiveSong)? onLive,
}) => _queued(
  status,
  cancel,
  (token) => _prepare(source, title, status, token, onLive),
);

/// The folder of a YouTube karaoke video downloaded for offline singing.
Future<Directory> karaokeVideoFolder(String url) async => Directory(
  '${(await cacheRoot()).path}/${cachePrefix}ytv-${await youtubeId(url)}',
);

/// Downloads YouTube karaoke video [url] to sing it with the key changed
/// and offline: its picture (at most 480 tall, the lyrics on it) and its
/// sound, without separating or recognizing anything, since the video is
/// already karaoke. Returns the song's folder, with `video.*` and `audio.*`.
Future<Directory> prepareKaraokeVideo(
  String url,
  String title,
  void Function(String) status, {
  CancelToken? cancel,
}) => _queued(status, cancel, (token) async {
  final cached = await karaokeVideoFolder(url);
  if (await cached.exists()) {
    await touchSong(cached, title);
    return cached;
  }
  Directory? work = await (await cacheRoot()).createTemp('video-');
  await _notify('start', 'Đang tải video karaoke…');
  void report(String text) {
    status(text);
    if (!token.isCancelled) _notify('update', text);
  }

  try {
    // The picture is most of the size, so most of the progress.
    await downloadYoutubeVideo(
      url,
      work,
      token,
      (f) => report(_percent('Đang tải video karaoke…', f * 0.8)),
    );
    final audio = await downloadYoutubeAudio(
      url,
      work,
      token,
      (f) => report(_percent('Đang tải video karaoke…', 0.8 + f * 0.2)),
    );
    final name = audio.split('/').last;
    await File(audio).rename('${work.path}/audio.${name.split('.').last}');
    token.check();
    await writeSongMeta(work, title);
    await work.rename(cached.path);
    work = null;
    await enforceCacheLimit(keep: cached);
    return cached;
  } on Object {
    token.check();
    rethrow;
  } finally {
    await _notify('stop');
    if (work != null && await work.exists()) await work.delete(recursive: true);
  }
});

/// Runs [work] like processing a song: after the song before it, with the
/// processing notification showing what [work] reports (its cancel button
/// cancels [work]'s token), for downloads a build with more features adds.
Future<Directory> runInBackground(
  String title,
  void Function(String) status,
  Future<Directory> Function(CancelToken token, void Function(String) report)
  work, {
  CancelToken? cancel,
}) => _queued(status, cancel, (token) async {
  await _notify('start', title);
  void report(String text) {
    status(text);
    if (!token.isCancelled) _notify('update', text);
  }

  try {
    return await work(token, report);
  } finally {
    await _notify('stop');
  }
});

/// The first file in [song] named [name] with any extension, or null.
Future<File?> songFile(Directory song, String name) async {
  await for (final entity in song.list()) {
    if (entity is File && entity.path.split('/').last.startsWith('$name.')) {
      return entity;
    }
  }
  return null;
}

/// Runs [work] after the song before it stops: songs are processed one at
/// a time, and the processing notification's cancel button stops the
/// current one.
Future<Directory> _queued(
  void Function(String) status,
  CancelToken? cancel,
  Future<Directory> Function(CancelToken) work,
) {
  final token = cancel ?? CancelToken();
  if (!_listening) {
    _listening = true;
    _service.setMethodCallHandler((call) async {
      if (call.method == 'cancel') _current?.cancel();
    });
  }
  final previous = _queue;
  final result = () async {
    if (!token.isCancelled) status('Đang chờ bài trước dừng…');
    await previous;
    token.check();
    _current = token;
    try {
      return await work(token);
    } finally {
      _current = null;
    }
  }();
  _queue = result.then<void>((_) {}, onError: (_) {});
  return result;
}

Future<Directory> _prepare(
  String source,
  String title,
  void Function(String) status,
  CancelToken cancel,
  void Function(LiveSong)? onLive,
) async {
  Directory? work;
  var notifying = false;
  void report(String text) {
    status(text);
    if (notifying && !cancel.isCancelled) _notify('update', text);
  }

  try {
    await removeStaleFolders();
    final root = await cacheRoot();
    status('Đang đọc audio…');
    // Key the cache on the YouTube video, or on the source file's bytes. A
    // cached song then opens without downloading or decoding again.
    final youtube = isYoutubeLink(source);
    final key = youtube
        ? 'yt-${await youtubeId(source)}'
        : await _sourceHash(source);
    final cached = Directory('${root.path}/$cachePrefix$key');
    if (await cached.exists()) {
      await touchSong(cached, title);
      return cached;
    }
    cancel.check();
    // From here on processing takes minutes, so keep it running in the
    // background with a notification.
    notifying = true;
    await _notify('start', 'Đang đọc audio…');
    work = await root.createTemp('song-');
    final dir = work.path;
    final String? input;
    if (youtube) {
      const downloading = 'Đang tải audio từ YouTube…';
      report(downloading);
      input = await downloadYoutubeAudio(
        source,
        work,
        cancel,
        (fraction) => report(_percent(downloading, fraction)),
      );
    } else {
      final uri = Uri.parse(source);
      input = uri.scheme == 'content'
          ? await FFmpegKitConfig.getSafParameterForRead(source)
          : uri.toFilePath();
    }
    if (input == null) throw StateError('Không mở được file.');
    await _convert([
      '-i',
      input,
      '-vn',
      '-ac',
      '2',
      '-ar',
      '44100',
      '-f',
      's16le',
      '$dir/mix.pcm',
    ], cancel);
    // The downloaded audio is only an input; keep it out of the cache.
    if (youtube) await File(input).delete();
    final mix = File('$dir/mix.pcm');
    final models = Directory('${root.path}/models-v1');
    await _models(
      models,
      [...spleeterModels, ...vietnameseModels],
      report,
      cancel,
    );
    final modelPath = models.path;
    final flag = cancel.flag;
    const raw = ['-f', 's16le', '-ar', '44100', '-ac', '2', '-i'];
    Future<void> toSpeechRate(String from, String to) => _convert([
      ...raw,
      '$dir/$from.pcm',
      '-ac',
      '1',
      '-ar',
      '16000',
      '-f',
      's16le',
      '$dir/$to.pcm',
    ], cancel);
    // Steps that do not depend on each other run side by side. A folder is
    // only removed once FFmpeg has stopped writing to it, even on errors.
    Future<void> settle(Future<Object?> work) =>
        work.then((_) {}, onError: (_) {});

    // The separator writes these as it goes; readers may open them first.
    for (final name in ['vocals', 'music']) {
      await File('$dir/$name.pcm').create();
    }
    final mixBytes = await mix.length();
    final song = onLive == null ? null : LiveSong('$dir/music.pcm', mixBytes);
    if (song != null) onLive!(song);
    final clock = Stopwatch()..start();
    var language = 'vi';
    // Shared flags: [separated] tells recognition that the vocal is complete;
    // [stop] ends recognition on a cancel or when separation fails.
    final separated = CancelToken();
    final stop = CancelToken();
    final unlisten = cancel.onCancel(stop.cancel);
    try {
      // The recognizer hears the mix, so convert it while separating, then
      // recognize each phrase as soon as its vocal is separated.
      final speech = toSpeechRate('mix', 'asr')..ignore();
      // Recognition progress is shown once separation is done.
      var showHeard = false;
      const recognizing = 'Đang nhận diện lời…';
      final recognized = speech.then(
        (_) => _inIsolate(
          _recognition(
            modelPath,
            dir,
            stop.flag,
            'vi',
            mixBytes,
            separated.flag,
          ),
          (fraction) {
            if (showHeard) report(_percent(recognizing, fraction));
          },
          (line) => song?.addLine(
            TimedText.fromJson((line as Map).cast<String, Object?>()),
          ),
        ),
      )..ignore();
      const separating = 'Đang tách giọng và nhận lời…';
      report(separating);
      try {
        await _inIsolate(_separation(modelPath, dir, flag), (fraction) {
          report(_percent(separating, fraction));
          song?.advance(
            (fraction * song.totalMs).round(),
            clock.elapsedMilliseconds,
          );
        });
      } on Object {
        stop.cancel();
        await settle(recognized);
        rethrow;
      } finally {
        await settle(speech);
      }
      separated.cancel();
      song?.advance(song.totalMs, clock.elapsedMilliseconds);
      await mix.delete();

      // Encode both tracks while the rest of the lyrics are recognized.
      Future<void> encode(String name) => _convert([
        ...raw,
        '$dir/$name.pcm',
        '-c:a',
        'aac',
        '-b:a',
        _bitrate,
        '$dir/$name.m4a',
      ], cancel);
      final saving = Future.wait([encode('vocals'), encode('music')])..ignore();
      try {
        showHeard = true;
        report(recognizing);
        await recognized;
        // Unsure Vietnamese: the song may be English. Try the English model
        // and keep whichever is surer; see _englishMargin.
        final vietnamese = await _confidence(dir, 'vi');
        if (vietnamese < _unsureVietnamese) {
          await _models(
            Directory('$modelPath/en'),
            englishModels,
            (text) => report(
              text.replaceFirst('Đang tải', 'Đang tải model tiếng Anh:'),
            ),
            cancel,
          );
          const english = 'Bài có vẻ là tiếng Anh, đang nhận diện lại…';
          report(english);
          await _inIsolate(
            _recognition(
              modelPath,
              dir,
              stop.flag,
              'en',
              mixBytes,
              separated.flag,
            ),
            (fraction) => report(_percent(english, fraction)),
          );
          if (await _confidence(dir, 'en') - vietnamese > _englishMargin) {
            language = 'en';
          }
        }
        await File('$dir/lyrics-$language.json').rename('$dir/lyrics.json');
      } on Object {
        stop.cancel();
        await settle(recognized);
        rethrow;
      } finally {
        await settle(saving);
      }
      await saving;
    } finally {
      unlisten();
      // Also keeps both flags alive until no isolate reads them.
      stop.cancel();
      separated.cancel();
    }
    for (final name in [
      'mix.pcm',
      'vocals.pcm',
      'music.pcm',
      'asr.pcm',
      'pauses.pcm',
      'lyrics-vi.json',
      'lyrics-en.json',
      'confidence-vi.txt',
      'confidence-en.txt',
    ]) {
      final file = File('$dir/$name');
      if (await file.exists()) await file.delete();
    }
    cancel.check();
    await writeSongMeta(work, title, language: language);
    await work.rename(cached.path);
    work = null;
    await enforceCacheLimit(keep: cached);
    return cached;
  } on Object {
    // Steps interrupted by a cancel can fail with their own errors.
    cancel.check();
    rethrow;
  } finally {
    if (notifying) await _notify('stop');
    if (work != null && await work.exists()) await work.delete(recursive: true);
  }
}
