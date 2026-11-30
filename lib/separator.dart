import 'dart:ffi';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:ffi/ffi.dart';

import 'cancel.dart';

// Layouts from the sherpa-onnx C API packaged by sherpa_onnx_android.
final class _Config extends Struct {
  external Pointer<Utf8> vocals;
  external Pointer<Utf8> accompaniment;
  external Pointer<Utf8> uvr;
  @Int32()
  external int threads;
  @Int32()
  external int debug;
  external Pointer<Utf8> provider;
}

final class _Stem extends Struct {
  external Pointer<Pointer<Float>> samples;
  @Int32()
  external int channels;
  @Int32()
  external int frames;
}

final class _Output extends Struct {
  external Pointer<_Stem> stems;
  @Int32()
  external int count;
  @Int32()
  external int rate;
}

/// Splits `mix.pcm` in [dir] into `vocals.pcm` and `music.pcm`.
/// Checks [cancel] before each block and reports the finished fraction.
void separate(
  String models,
  String dir,
  CancelFlag cancel,
  void Function(double) progress,
) {
  final lib = DynamicLibrary.open('libsherpa-onnx-c-api.so');
  final create = lib
      .lookupFunction<
        Pointer<Void> Function(Pointer<_Config>),
        Pointer<Void> Function(Pointer<_Config>)
      >('SherpaOnnxCreateOfflineSourceSeparation');
  final process = lib
      .lookupFunction<
        Pointer<_Output> Function(
          Pointer<Void>,
          Pointer<Pointer<Float>>,
          Int32,
          Int32,
          Int32,
        ),
        Pointer<_Output> Function(
          Pointer<Void>,
          Pointer<Pointer<Float>>,
          int,
          int,
          int,
        )
      >('SherpaOnnxOfflineSourceSeparationProcess');
  final freeOutput = lib
      .lookupFunction<
        Void Function(Pointer<_Output>),
        void Function(Pointer<_Output>)
      >('SherpaOnnxDestroySourceSeparationOutput');
  final destroy = lib
      .lookupFunction<
        Void Function(Pointer<Void>),
        void Function(Pointer<Void>)
      >('SherpaOnnxDestroyOfflineSourceSeparation');
  using((arena) {
    final config = arena<_Config>();
    config.ref
      ..vocals = '$models/vocals.fp16.onnx'.toNativeUtf8(allocator: arena)
      ..accompaniment = '$models/accompaniment.fp16.onnx'.toNativeUtf8(
        allocator: arena,
      )
      ..threads = 2
      ..provider = 'cpu'.toNativeUtf8(allocator: arena);
    final model = create(config);
    if (model == nullptr) throw StateError('Không mở được model tách giọng.');
    final files = <RandomAccessFile>[];
    try {
      final input = File('$dir/mix.pcm').openSync();
      files.add(input);
      final outputs = <RandomAccessFile>[];
      for (final name in ['vocals', 'music']) {
        final file = File('$dir/$name.pcm').openSync(mode: FileMode.write);
        files.add(file);
        outputs.add(file);
      }
      const rate = 44100;
      // 20 s blocks: in tools/eval, 35% faster than 10 s with the same
      // backing track quality, as fewer blocks repeat the 1 s context.
      const block = rate * 20;
      const margin = rate;
      final total = input.lengthSync() ~/ 4;
      if (total == 0) throw StateError('File audio rỗng.');
      final channels = arena<Pointer<Float>>(2);
      for (var c = 0; c < 2; c++) {
        channels[c] = arena<Float>(block + 2 * margin + 8192);
      }
      for (var begin = 0; begin < total; begin += block) {
        cancel.check();
        final first = max(0, begin - margin);
        final end = min(total, begin + block);
        final n = min(total, end + margin) - first;
        input.setPositionSync(first * 4);
        // The spectral model returns whole hop windows. Add a silent tail so
        // even the final partial window contains every original sample.
        final padded = ((n + 4095) ~/ 4096 + 1) * 4096;
        final raw = input.readSync(n * 4).buffer.asInt16List();
        for (var c = 0; c < 2; c++) {
          final buffer = channels[c].asTypedList(padded);
          buffer.fillRange(n, padded, 0);
          for (var i = 0; i < n; i++) {
            buffer[i] = raw[i * 2 + c] / 32768;
          }
        }
        final result = process(model, channels, 2, padded, rate);
        if (result == nullptr) throw StateError('Tách giọng thất bại.');
        try {
          if (result.ref.count != 2 || result.ref.rate != rate) {
            throw StateError('Model trả về sai định dạng.');
          }
          for (var s = 0; s < 2; s++) {
            final stem = result.ref.stems[s];
            if (stem.channels != 2 || stem.frames < end - first) {
              throw StateError('Track bị thiếu mẫu.');
            }
            final pcm = Int16List((end - begin) * 2);
            for (var c = 0; c < 2; c++) {
              final channel = stem.samples[c].asTypedList(stem.frames);
              for (var i = begin; i < end; i++) {
                pcm[(i - begin) * 2 + c] = (channel[i - first] * 32768)
                    .round()
                    .clamp(-32768, 32767);
              }
            }
            outputs[s].writeFromSync(pcm.buffer.asUint8List());
          }
        } finally {
          freeOutput(result);
        }
        progress(end / total);
      }
    } finally {
      for (final f in files) {
        f.closeSync();
      }
      destroy(model);
    }
  });
}
