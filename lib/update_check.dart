import 'dart:convert';
import 'dart:io';

import 'package:package_info_plus/package_info_plus.dart';

import 'app_links.dart';
import 'song_cache.dart';

/// The GitHub repository releases come from. Builds of a private fork set
/// it, and [updateToken], with --dart-define.
const updateRepo = String.fromEnvironment(
  'UPDATE_REPO',
  defaultValue: 'KaranyProduction/karany',
);

/// A token that can read [updateRepo], for a private one; empty for a
/// public repository.
const updateToken = String.fromEnvironment('UPDATE_TOKEN');

/// The newest release, as GitHub lists it. Sideloaded apps get no store
/// updates, so the app looks here and tells the user.
const _latestRelease =
    'https://api.github.com/repos/$updateRepo/releases/latest';

/// Where to get it in a browser: always the newest APK. Only for a public
/// repository; a browser cannot download a private one's.
const latestApkUrl =
    'https://github.com/$updateRepo/releases/latest/download/karany.apk';

/// Whether the browser can download updates (see [latestApkUrl]).
const browserCanUpdate = updateToken == '';

/// Headers for GitHub's API, with the token when there is one.
void githubHeaders(HttpHeaders headers, {String? accept}) {
  headers
    ..set(HttpHeaders.acceptHeader, accept ?? 'application/vnd.github+json')
    ..set(HttpHeaders.userAgentHeader, 'Karany ($websiteUrl)');
  if (updateToken.isNotEmpty) {
    headers.set(HttpHeaders.authorizationHeader, 'Bearer $updateToken');
  }
}

/// GitHub is asked at most this often on its own: releases can come
/// several a day, and GitHub allows 60 requests an hour per address.
const _checkEvery = Duration(hours: 3);

/// Whether version [a] ("1.0.10", "v1.0.10") is newer than [b].
bool isNewerVersion(String a, String b) {
  List<int> parts(String v) => [
    for (final p
        in v.replaceFirst(RegExp('^v'), '').split('+').first.split('.'))
      int.tryParse(p) ?? 0,
  ];
  final x = parts(a), y = parts(b);
  for (var i = 0; i < 3; i++) {
    final d = (i < x.length ? x[i] : 0) - (i < y.length ? y[i] : 0);
    if (d != 0) return d > 0;
  }
  return false;
}

Future<File> _stateFile() async =>
    File('${(await cacheRoot()).path}/update.json');

Future<Map<String, Object?>> _readState() async {
  try {
    return (jsonDecode(await (await _stateFile()).readAsString()) as Map)
        .cast<String, Object?>();
  } on Object {
    return {};
  }
}

Future<void> _writeState(Map<String, Object?> state) async {
  try {
    await (await _stateFile()).writeAsString(jsonEncode(state));
  } on Object {
    // Only means asking GitHub again next time.
  }
}

/// Where a GitHub [release] has the APK, and its SHA-256 as GitHub reports
/// it (hex), if it does: the download link, and the API link that also
/// works with a token for a private repository.
Map<String, Object?> releaseApk(Map<dynamic, dynamic> release) {
  for (final asset in release['assets'] as List? ?? const []) {
    if (asset is! Map || '${asset['name']}'.endsWith('.apk') != true) continue;
    final digest = asset['digest'] as String? ?? '';
    return {
      'apk': asset['browser_download_url'],
      'asset': asset['url'],
      if (digest.startsWith('sha256:')) 'sha256': digest.substring(7),
    };
  }
  return {};
}

/// The APK of the newest release and its SHA-256, as last asked.
Future<({String url, String? asset, String? sha256})?> latestApk() async {
  final state = await _readState();
  final url = state['apk'] as String?;
  return url == null
      ? null
      : (
          url: url,
          asset: state['asset'] as String?,
          sha256: state['sha256'] as String?,
        );
}

/// The newest release's version, from GitHub when [force]d or when the
/// last answer is older than [_checkEvery], else the last answer. Null
/// when GitHub cannot be reached and nothing is known yet.
Future<String?> _latest(
  Map<String, Object?> state, {
  required bool force,
}) async {
  var latest = state['latest'] as String?;
  final checked = state['checked'] as int? ?? 0;
  final due =
      DateTime.now().millisecondsSinceEpoch - checked >
      _checkEvery.inMilliseconds;
  if (latest != null && !due && !force) return latest;
  String? fetched;
  Map<String, Object?> asset = {};
  final client = HttpClient()..connectionTimeout = const Duration(seconds: 10);
  try {
    final request = await client.getUrl(Uri.parse(_latestRelease));
    githubHeaders(request.headers);
    final response = await request.close().timeout(const Duration(seconds: 10));
    if (response.statusCode == 200) {
      final body = await response.transform(utf8.decoder).join();
      final release = jsonDecode(body) as Map;
      final tag = release['tag_name'] as String?;
      fetched = tag?.replaceFirst(RegExp('^v'), '');
      asset = releaseApk(release);
    }
  } on Object {
    if (force) rethrow;
  } finally {
    client.close(force: true);
  }
  if (force && fetched == null) {
    throw StateError('GitHub did not answer');
  }
  latest = fetched ?? latest;
  await _writeState({
    ...state,
    'latest': ?latest,
    if (fetched != null) ...{
      'apk': null,
      'asset': null,
      'sha256': null,
      ...asset,
    },
    'checked': DateTime.now().millisecondsSinceEpoch,
  });
  return latest;
}

/// The newer version available, or null when this one is the newest, the
/// user dismissed that version, or GitHub cannot be reached.
Future<String?> newerVersion() async {
  try {
    final current = (await PackageInfo.fromPlatform()).version;
    final state = await _readState();
    final latest = await _latest(state, force: false);
    if (latest == null || !isNewerVersion(latest, current)) return null;
    if (state['dismissed'] == latest) return null;
    return latest;
  } on Object {
    return null;
  }
}

/// Asks GitHub now, as the user asked to: the newer version, or null when
/// this one is the newest, even if the user dismissed it before. Throws
/// when GitHub cannot be reached.
Future<String?> checkForUpdateNow() async {
  final current = (await PackageInfo.fromPlatform()).version;
  final state = await _readState()
    ..remove('dismissed');
  final latest = await _latest(state, force: true);
  return latest != null && isNewerVersion(latest, current) ? latest : null;
}

/// The user does not want to hear about [version] again.
Future<void> dismissVersion(String version) async =>
    _writeState({...await _readState(), 'dismissed': version});
