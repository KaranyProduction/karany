import 'dart:async';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path_provider/path_provider.dart';

import 'app_links.dart';
import 'update_check.dart';

const _audio = MethodChannel('karaoke_anything/audio');

/// Where an update is.
enum UpdateStep {
  /// Nothing started.
  idle,

  /// Downloading the APK; see [AppUpdater.progress].
  downloading,

  /// The system installer was opened.
  installing,

  /// The user must first let Karany install apps, in the Settings screen
  /// that was opened.
  needsPermission,

  /// Download or install failed; see [AppUpdater.error].
  failed,
}

/// Downloads a new release inside the app and opens the system installer
/// on it, so updating takes one tap on Install instead of a trip through the
/// browser and the Downloads folder.
class AppUpdater extends ChangeNotifier with WidgetsBindingObserver {
  AppUpdater._();

  static final instance = AppUpdater._();

  UpdateStep step = UpdateStep.idle;

  /// Share downloaded, 0 to 1, or null while the size is unknown.
  double? progress;
  String? error;
  String? _apk;
  bool _busy = false;

  void _set(UpdateStep next, {String? error}) {
    step = next;
    this.error = error;
    notifyListeners();
  }

  static Future<Directory> _folder() async =>
      Directory('${(await getTemporaryDirectory()).path}/updates');

  /// Downloads [version] if not done yet, checks it, and installs it.
  Future<void> update(String version) async {
    if (_busy) return;
    _busy = true;
    try {
      final apk = _apk ?? await _download(version);
      _apk = apk;
      await _install(apk);
    } on Object catch (e) {
      _set(
        UpdateStep.failed,
        error: e is StateError
            ? e.message
            : 'Không tải được bản mới. Kiểm tra mạng rồi thử lại.',
      );
    } finally {
      _busy = false;
    }
  }

  Future<String> _download(String version) async {
    final source = await latestApk();
    if (source == null) throw StateError('Chưa biết link tải bản mới.');
    final folder = await _folder();
    final file = File('${folder.path}/karany-$version.apk');
    if (await file.exists() && await _matches(file, source.sha256)) {
      return file.path;
    }
    // Only one update is kept.
    if (await folder.exists()) await folder.delete(recursive: true);
    await folder.create(recursive: true);
    progress = 0;
    _set(UpdateStep.downloading);
    final part = File('${file.path}.part');
    final client = HttpClient()
      ..connectionTimeout = const Duration(seconds: 15);
    try {
      final response = await _open(client, source.url, source.asset);
      if (response.statusCode != 200) {
        throw HttpException('HTTP ${response.statusCode}');
      }
      final total = response.contentLength;
      final sink = part.openWrite();
      var received = 0;
      var shown = -1;
      try {
        await for (final chunk in response.timeout(
          const Duration(seconds: 30),
        )) {
          sink.add(chunk);
          received += chunk.length;
          if (total > 0) {
            final percent = received * 100 ~/ total;
            if (percent != shown) {
              shown = percent;
              progress = received / total;
              notifyListeners();
            }
          }
        }
      } finally {
        await sink.close();
      }
    } finally {
      client.close(force: true);
    }
    if (!await _matches(part, source.sha256)) {
      await part.delete();
      throw StateError('File tải về bị lỗi. Thử lại nhé.');
    }
    await part.rename(file.path);
    return file.path;
  }

  /// The APK's download. A private repository's goes through the API with
  /// the token, which answers with a redirect to the file; the token must
  /// not go along to that host.
  static Future<HttpClientResponse> _open(
    HttpClient client,
    String url,
    String? asset,
  ) async {
    if (updateToken.isEmpty || asset == null) {
      final request = await client.getUrl(Uri.parse(url));
      request.headers.set(HttpHeaders.userAgentHeader, 'Karany ($websiteUrl)');
      return request.close();
    }
    final request = await client.getUrl(Uri.parse(asset))
      ..followRedirects = false;
    githubHeaders(request.headers, accept: 'application/octet-stream');
    final response = await request.close();
    if (!response.isRedirect) return response;
    await response.drain<void>();
    final location = response.headers.value(HttpHeaders.locationHeader);
    if (location == null) throw const HttpException('No redirect target');
    final file = await client.getUrl(Uri.parse(asset).resolve(location));
    file.headers.set(HttpHeaders.userAgentHeader, 'Karany ($websiteUrl)');
    return file.close();
  }

  /// Whether [file] has the SHA-256 GitHub reports, when it reports one.
  static Future<bool> _matches(File file, String? expected) async {
    if (expected == null) return true;
    final digest = await sha256.bind(file.openRead()).first;
    return digest.toString() == expected.toLowerCase();
  }

  Future<void> _install(String apk) async {
    final status = await _audio.invokeMethod<String>('installUpdate', {
      'path': apk,
    });
    if (status == 'permission') {
      // Back from Settings, install if it was allowed.
      WidgetsBinding.instance.addObserver(this);
      _set(UpdateStep.needsPermission);
    } else {
      _set(UpdateStep.installing);
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state != AppLifecycleState.resumed ||
        step != UpdateStep.needsPermission) {
      return;
    }
    _audio.invokeMethod<bool>('canInstallUpdates').then((allowed) {
      final apk = _apk;
      if (allowed != true || apk == null) return;
      WidgetsBinding.instance.removeObserver(this);
      _install(apk).catchError(
        (_) => _set(UpdateStep.failed, error: 'Không mở được trình cài đặt.'),
      );
    });
  }

  /// What to show under an update offer.
  String describe() => switch (step) {
    UpdateStep.idle => 'Tải và cài ngay trong app, bài đã tạo vẫn giữ nguyên.',
    UpdateStep.downloading =>
      progress == null
          ? 'Đang tải…'
          : 'Đang tải ${(progress! * 100).round()}%…',
    UpdateStep.installing => 'Bấm Cài đặt trên màn hình Android để cập nhật.',
    UpdateStep.needsPermission =>
      'Bật "Cho phép từ nguồn này" cho $appName rồi quay lại app.',
    UpdateStep.failed => error ?? 'Không cập nhật được.',
  };

  /// Removes downloaded updates, once one is installed.
  static Future<void> cleanUp() async {
    try {
      final folder = await _folder();
      if (await folder.exists()) await folder.delete(recursive: true);
    } on Object {
      // Only takes space until the cache is cleared.
    }
  }
}
