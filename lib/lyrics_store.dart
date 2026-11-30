import 'dart:convert';
import 'dart:io';
import 'dart:isolate';

import 'lyrics_align.dart';
import 'lyrics_search.dart';

// Files in a processed song's folder:
//   lyrics.json  lines the player shows
//   asr.json     lines from speech recognition, kept once lyrics are pasted
//   lyrics.txt   lyrics the user pasted
//   lyrics_source.json  where the shown lyrics came from; absent until the
//                       app has looked for lyrics online
File _shown(Directory song) => File('${song.path}/lyrics.json');
File _source(Directory song) => File('${song.path}/lyrics_source.json');
File _recognized(Directory song) => File('${song.path}/asr.json');
File _pasted(Directory song) => File('${song.path}/lyrics.txt');

List<TimedText> _decode(String json) => [
  for (final line in jsonDecode(json) as List)
    TimedText.fromJson(line as Map<String, Object?>),
];

Future<List<TimedText>> readLyrics(Directory song) async =>
    _decode(await _shown(song).readAsString());

/// Lyrics the user pasted for [song], or null if it shows recognized text.
Future<String?> pastedLyrics(Directory song) async {
  final file = _pasted(song);
  return await file.exists() ? file.readAsString() : null;
}

Future<String> _recognizedJson(Directory song) async =>
    (await _recognized(song).exists() ? _recognized(song) : _shown(song))
        .readAsString();

/// The lyrics speech recognition produced for [song], whatever is shown.
Future<List<TimedText>> recognizedLyrics(Directory song) async =>
    _decode(await _recognizedJson(song));

/// Aligns [text] to [song]'s recognized lyrics without saving anything.
Future<AlignedLyrics> alignPasted(Directory song, String text) async {
  final json = await _recognizedJson(song);
  final lines = lyricLines(text);
  return Isolate.run(() => alignLyrics(_decode(json), lines));
}

/// Checks [synced] lyrics against [song]'s recognition; see
/// [fitSyncedLyrics]. Null if they belong to another version.
Future<FittedLyrics?> fitSynced(Directory song, List<TimedText> synced) async {
  final json = await _recognizedJson(song);
  return Isolate.run(() => fitSyncedLyrics(_decode(json), synced));
}

/// Where the shown lyrics come from.
class LyricsSource {
  const LyricsSource(this.kind, {this.track = '', this.artist = ''});

  factory LyricsSource.fromJson(Map<String, Object?> json) => LyricsSource(
    LyricsKind.values.byName(json['kind'] as String),
    track: json['track'] as String? ?? '',
    artist: json['artist'] as String? ?? '',
  );

  final LyricsKind kind;
  final String track;
  final String artist;

  Map<String, Object> toJson() => {
    'kind': kind.name,
    if (track.isNotEmpty) 'track': track,
    if (artist.isNotEmpty) 'artist': artist,
  };
}

enum LyricsKind {
  /// Online lyrics timed by aligning them to the recognition.
  online,

  /// Online lyrics with their own synced times, checked against the song.
  onlineSynced,

  /// Lyrics the user pasted.
  pasted,

  /// Recognized lyrics, chosen by the user over online ones.
  recognized,

  /// Recognized lyrics: the online search found nothing that fits.
  notFound,
}

/// Where [song]'s lyrics come from, or null if nobody has looked online.
Future<LyricsSource?> lyricsSource(Directory song) async {
  // Lyrics pasted before sources were recorded must not be replaced.
  if (!await _source(song).exists() && await _pasted(song).exists()) {
    return const LyricsSource(LyricsKind.pasted);
  }
  try {
    return LyricsSource.fromJson(
      jsonDecode(await _source(song).readAsString()) as Map<String, Object?>,
    );
  } on Object {
    return null;
  }
}

Future<void> _setSource(Directory song, LyricsSource source) =>
    _source(song).writeAsString(jsonEncode(source.toJson()));

/// Shows [lines] for [song] from now on, keeping the recognized lines so
/// the user can go back to them. [text] is what the user pasted.
Future<void> savePasted(
  Directory song,
  String text,
  List<TimedText> lines, {
  LyricsSource source = const LyricsSource(LyricsKind.pasted),
}) async {
  if (!await _recognized(song).exists()) {
    await _shown(song).copy(_recognized(song).path);
  }
  await _shown(song)
      .writeAsString(jsonEncode([for (final l in lines) l.toJson()]));
  await _pasted(song).writeAsString(text);
  await _setSource(song, source);
}

LyricsSource _sourceOf(LyricsChoice choice) => LyricsSource(
  choice.synced ? LyricsKind.onlineSynced : LyricsKind.online,
  track: choice.match.track,
  artist: choice.match.artist,
);

/// Looks for [song]'s lyrics online by [title] and shows them if one result
/// clearly fits; see [chooseLyrics]. Does nothing once lyrics were looked up
/// or chosen. Returns the choice, or null. Network errors are thrown and
/// leave the song to be tried again later.
Future<LyricsChoice?> findLyricsOnline(
  Directory song,
  String title,
  Duration? length, {
  Future<List<LyricsMatch>> Function(String) search = searchAllLyrics,
}) async {
  if (await lyricsSource(song) != null) return null;
  final matches = await search(title);
  final json = await _recognizedJson(song);
  final choice = await Isolate.run(
    () => chooseLyrics(_decode(json), matches, length),
  );
  if (choice == null) {
    await _setSource(song, const LyricsSource(LyricsKind.notFound));
    return null;
  }
  await savePasted(
    song,
    choice.match.lyrics,
    choice.lines,
    source: _sourceOf(choice),
  );
  return choice;
}

/// Shows [match], picked by the user from online results, timed to [song].
Future<LyricsChoice> useLyrics(
  Directory song,
  LyricsMatch match,
  Duration? length,
) async {
  final json = await _recognizedJson(song);
  final choice = await Isolate.run(
    () => timeLyrics(_decode(json), match, length),
  );
  await savePasted(song, match.lyrics, choice.lines, source: _sourceOf(choice));
  return choice;
}

/// Goes back to the lyrics speech recognition produced.
Future<void> restoreRecognized(Directory song) async {
  // Remembered even if nothing changes, so the app stops offering lyrics.
  await _setSource(song, const LyricsSource(LyricsKind.recognized));
  if (!await _recognized(song).exists()) return;
  await _recognized(song).copy(_shown(song).path);
  await _recognized(song).delete();
  if (await _pasted(song).exists()) await _pasted(song).delete();
}
