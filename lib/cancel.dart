import 'dart:ffi';

import 'package:ffi/ffi.dart';

/// Thrown when the user stops processing a song.
class CancelledException implements Exception {
  const CancelledException();

  @override
  String toString() => 'Đã hủy xử lý.';
}

/// A cancel flag that worker isolates can read while they run synchronous
/// loops. Those loops never yield to the event loop, so a message would not
/// reach them; native memory is visible to every isolate at once.
class CancelFlag {
  const CancelFlag(this.address);

  final int address;

  bool get isSet => Pointer<Int32>.fromAddress(address).value != 0;

  void check() {
    if (isSet) throw const CancelledException();
  }
}

class CancelToken implements Finalizable {
  CancelToken() : _flag = calloc<Int32>() {
    // Freed only when the token is unreachable. Code that hands [flag] to an
    // isolate holds the token until that isolate finishes.
    _finalizer.attach(this, _flag.cast(), detach: this);
  }

  static final _finalizer = NativeFinalizer(calloc.nativeFree);

  final Pointer<Int32> _flag;
  final _listeners = <void Function()>[];

  CancelFlag get flag => CancelFlag(_flag.address);

  bool get isCancelled => _flag.value != 0;

  void cancel() {
    if (isCancelled) return;
    _flag.value = 1;
    for (final listener in [..._listeners]) {
      listener();
    }
  }

  /// Runs [listener] on cancel. Returns a function that unregisters it.
  void Function() onCancel(void Function() listener) {
    _listeners.add(listener);
    return () => _listeners.remove(listener);
  }

  void check() {
    if (isCancelled) throw const CancelledException();
  }
}
