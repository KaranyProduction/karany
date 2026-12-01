import 'dart:io';

import 'package:flutter/services.dart';

import 'cancel.dart';
import 'lyrics_align.dart';

const _channel = MethodChannel('karaoke_anything/youtube');

const _hosts = {
  'youtube.com',
  'www.youtube.com',
  'm.youtube.com',
  'music.youtube.com',
  'youtu.be',
};

final _url = RegExp(r'https?://[^\s<>"]+');

/// The first YouTube link in [text], such as the message YouTube's Share
/// button sends ("Title https://youtu.be/ID?si=…"). Returns null if none.
String? findYoutubeLink(String text) {
  for (final match in _url.allMatches(text)) {
    final link = match.group(0)!;
    final uri = Uri.tryParse(link);
    if (uri != null && _hosts.contains(uri.host.toLowerCase())) return link;
  }
  return null;
}

bool isYoutubeLink(String source) => findYoutubeLink(source) == source;

/// Whether [title] names a karaoke video. Those already show the lyrics on
/// screen, so they play as they are instead of being separated.
bool isKaraokeVideo(String title) =>
    composeLowercase(title).contains('karaoke');

class YoutubeVideo {
  YoutubeVideo(Map<Object?, Object?> data)
    : id = data['id'] as String,
      title = data['title'] as String,
      uploader = data['uploader'] as String,
      duration = Duration(seconds: data['duration'] as int),
      description = data['description'] as String? ?? '';

  final String id;
  final String title;
  final String uploader;
  final Duration duration;
  final String description;
}

// Description lines that are not lyrics: links, tags, credits, contacts.
final _notLyrics = RegExp(
  r'https?://|www\.|@|#|©|℗|\||official|subscribe|đăng ký|facebook|'
  r'instagram|tiktok|spotify|youtube|liên hệ|booking|hotline|email',
  caseSensitive: false,
);
final _credit = RegExp(r'^[^:]{1,30}:\s*\S');

/// The lyrics in a video description, or null if it has none. Keeps the
/// longest run of lyric-like lines; blank lines between verses do not end it.
String? lyricsFromDescription(String description) {
  final runs = <List<String>>[];
  var run = <String>[];
  var blanks = 0;
  for (final raw in description.split('\n')) {
    final line = raw.trim();
    if (line.isEmpty) {
      blanks++;
      if (blanks > 2 && run.isNotEmpty) {
        runs.add(run);
        run = [];
      }
      continue;
    }
    final lyric =
        !_notLyrics.hasMatch(line) &&
        !_credit.hasMatch(line) &&
        syllables(line).length >= 2;
    if (lyric) {
      if (blanks > 0 && run.isNotEmpty) run.add('');
      run.add(line);
    } else if (run.isNotEmpty) {
      runs.add(run);
      run = [];
    }
    blanks = 0;
  }
  if (run.isNotEmpty) runs.add(run);
  if (runs.isEmpty) return null;
  int sung(List<String> lines) => lines.where((l) => l.isNotEmpty).length;
  final best = runs.reduce((a, b) => sung(b) > sung(a) ? b : a);
  return sung(best) >= 4 ? best.join('\n') : null;
}

/// A video in YouTube search results.
class YoutubeResult {
  YoutubeResult(Map<Object?, Object?> data)
    : id = data['id'] as String,
      url = data['url'] as String,
      title = data['title'] as String,
      uploader = data['uploader'] as String,
      duration = Duration(seconds: data['duration'] as int),
      views = data['views'] as int,
      thumbnail = data['thumbnail'] as String;

  final String id;
  final String url;
  final String title;
  final String uploader;
  final Duration duration;

  /// Negative when unknown.
  final int views;

  /// Empty when there is none.
  final String thumbnail;
}

/// A page of search results; [more] when the next page can be loaded.
typedef YoutubePage = ({List<YoutubeResult> items, bool more});

YoutubePage _page(Map<Object?, Object?> data) => (
  items: [
    for (final item in data['items'] as List)
      YoutubeResult(item as Map<Object?, Object?>),
  ],
  more: data['more'] as bool,
);

/// Songs on YouTube for [query]: videos of 30 seconds to 20 minutes, without
/// shorts and live streams.
Future<YoutubePage> searchYoutube(String query) async =>
    _page(await _call<Map<Object?, Object?>>('search', {'query': query}));

/// The next page of the last [searchYoutube].
Future<YoutubePage> searchYoutubeMore() async =>
    _page(await _call<Map<Object?, Object?>>('searchMore', {}));

/// "1,2 Tr lượt xem", or empty when [views] is unknown.
String formatViews(int views) {
  if (views < 0) return '';
  String short(double value, String unit) {
    final text = value >= 10
        ? value.round().toString()
        : value.toStringAsFixed(1).replaceFirst(RegExp(r'\.0$'), '');
    return '${text.replaceAll('.', ',')} $unit';
  }

  final count = views >= 1e9
      ? short(views / 1e9, 'T')
      : views >= 1e6
      ? short(views / 1e6, 'Tr')
      : views >= 1e3
      ? short(views / 1e3, 'N')
      : '$views';
  return '$count lượt xem';
}

/// What to tell the user about a failed YouTube call.
String youtubeErrorMessage(PlatformException error) => switch (error.code) {
  'invalid_link' => 'Link này không phải video YouTube.',
  'live' => 'Chưa hỗ trợ video đang phát trực tiếp.',
  'age_restricted' =>
    'Video giới hạn độ tuổi cần đăng nhập, app không tải được.',
  'private' => 'Video ở chế độ riêng tư.',
  'geo' => 'Video không xem được ở quốc gia này.',
  'paid' => 'Video yêu cầu trả phí hoặc hội viên.',
  'bot_check' =>
    'YouTube đang yêu cầu xác minh không phải bot. Hãy thử lại sau '
        'hoặc đổi mạng.',
  'unavailable' => 'Video không còn hoặc không xem được.',
  'no_audio' => 'Không tìm thấy luồng audio của video.',
  'no_video' => 'Không tìm thấy luồng hình của video.',
  'forbidden' =>
    'YouTube từ chối tải audio. Có thể cần cập nhật NewPipeExtractor.',
  'network' => 'Lỗi mạng khi tải từ YouTube. Kiểm tra kết nối rồi thử lại.',
  _ =>
    'Không đọc được video. YouTube có thể vừa thay đổi, cần cập nhật '
        'NewPipeExtractor.',
};

Future<T> _call<T>(String method, Map<String, Object?> args) async {
  try {
    final result = await _channel.invokeMethod<T>(method, args);
    if (result == null) {
      throw StateError(youtubeErrorMessage(PlatformException(code: '')));
    }
    return result;
  } on PlatformException catch (error) {
    if (error.code == 'cancelled') throw const CancelledException();
    throw StateError(youtubeErrorMessage(error));
  }
}

/// The video ID from the link, without network access.
Future<String> youtubeId(String url) => _call<String>('id', {'url': url});

Future<YoutubeVideo> youtubeInfo(String url) async =>
    YoutubeVideo(await _call<Map<Object?, Object?>>('info', {'url': url}));

/// Downloads the video's audio into [directory] and returns the file path.
Future<String> downloadYoutubeAudio(
  String url,
  Directory directory,
  CancelToken cancel,
  void Function(double) progress,
) => _download('download', url, directory, cancel, progress);

/// Downloads the video's picture alone, at most [maxHeight] tall, into
/// [directory] and returns the file path.
Future<String> downloadYoutubeVideo(
  String url,
  Directory directory,
  CancelToken cancel,
  void Function(double) progress, {
  int maxHeight = 480,
}) => _download('downloadVideo', url, directory, cancel, progress, {
  'maxHeight': maxHeight,
});

Future<String> _download(
  String method,
  String url,
  Directory directory,
  CancelToken cancel,
  void Function(double) progress, [
  Map<String, Object?> extra = const {},
]) async {
  cancel.check();
  _channel.setMethodCallHandler((call) async {
    if (call.method == 'progress') progress((call.arguments as num).toDouble());
  });
  final unlisten = cancel.onCancel(
    () => _channel.invokeMethod<void>('cancel').ignore(),
  );
  try {
    return await _call<String>(method, {
      'url': url,
      'directory': directory.path,
      ...extra,
    });
  } finally {
    unlisten();
    _channel.setMethodCallHandler(null);
  }
}
