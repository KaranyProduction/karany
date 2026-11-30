import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:karaoke_anything/lyrics_align.dart';
import 'package:karaoke_anything/lyrics_search.dart';
import 'package:karaoke_anything/lyrics_store.dart';

const _song = [
  'Sao không ôm anh như lần đầu tiên em đến',
  'Sao không hôn anh như ngày nào còn lưu luyến',
  'Mai em ra đi ngôi nhà này hoang vu lắm',
  'Ngày mai em đi biết đâu em còn quay về',
];

/// Recognition of [_song] with a few words misheard, one line per 5 s.
final _recognized = [
  const TimedText(10000, 14000, 'sao không ủng anh như lần đầu tiên em đi'),
  const TimedText(15000, 19000, 'sao không hôm anh như ngày nào cơm lưu lên'),
  const TimedText(20000, 24000, 'mai em ra đi ngôi nhà này hoang vu lắm'),
  const TimedText(25000, 29000, 'ngày mai em đi biết đâu em còn quay về'),
];

LyricsMatch _match(
  String track,
  List<String> lines, {
  Duration duration = const Duration(seconds: 200),
  List<TimedText> synced = const [],
}) => LyricsMatch(
  track: track,
  artist: 'Lê Hiếu',
  duration: duration,
  lyrics: lines.join('\n'),
  synced: synced,
);

void main() {
  group('chooseLyrics', () {
    test('picks the result that accounts for the most of the song', () {
      final choice = chooseLyrics(_recognized, [
        _match('Bài khác', ['Em ơi Hà Nội phố', 'Ta còn em mùi hoàng lan']),
        _match('Bản thiếu câu', _song.sublist(0, 2)),
        _match('Ngày Mai Em Đi', _song),
      ], null)!;
      expect(choice.match.track, 'Ngày Mai Em Đi');
      expect(choice.synced, isFalse);
      expect(choice.lines.map((l) => l.text), _song);
      expect(choice.lines[2].start, closeTo(20000, 500));
    });

    test('among uploads of the same lyrics, prefers synced times that fit', () {
      final recognized = [
        ..._recognized,
        for (var i = 0; i < _song.length; i++)
          TimedText(30000 + i * 5000, 34000 + i * 5000, _song[i]),
      ];
      final synced = [
        for (var i = 0; i < 8; i++)
          TimedText(10000 + (i % 4) * 5000 + (i ~/ 4) * 20000, 0, _song[i % 4]),
      ];
      final plain = _match('Ngày Mai Em Đi', [..._song, ..._song]);
      final timed = _match(
        'Ngày Mai Em Đi (Remix)',
        [..._song, ..._song],
        duration: const Duration(seconds: 61),
        synced: synced,
      );
      const length = Duration(seconds: 60);
      final choice = chooseLyrics(recognized, [plain, timed], length)!;
      expect(choice.match.track, 'Ngày Mai Em Đi (Remix)');
      expect(choice.synced, isTrue);
      const good = LyricsFit(0.7, 0.6), alsoGood = LyricsFit(0.69, 0.6);
      expect(
        rankLyrics([(plain, good), (timed, alsoGood)], length).first.$1,
        timed,
      );
      // A clearly better match still wins over synced times.
      expect(
        rankLyrics([
          (plain, const LyricsFit(0.9, 0.8)),
          (timed, const LyricsFit(0.5, 0.4)),
        ], length).first.$1,
        plain,
      );
    });

    test('long lyrics of another song do not count as a fit', () {
      // Covers much of the recognition through common words, but few of
      // its own words match: like an Eminem verse against a pop song.
      expect(const LyricsFit(0.30, 0.05).good, isFalse);
      expect(const LyricsFit(0.33, 0.31).good, isTrue);
      final ranked = rankLyrics([
        (_match('Lời dài', ['x']), const LyricsFit(0.45, 0.05)),
        (_match('Đúng bài', ['y']), const LyricsFit(0.40, 0.30)),
      ], null);
      expect(ranked.first.$1.track, 'Đúng bài');
    });

    test('leaves the song alone when nothing fits', () {
      expect(
        chooseLyrics(_recognized, [
          _match('Bài khác', ['Em ơi Hà Nội phố', 'Ta còn em mùi hoàng lan']),
        ], null),
        isNull,
      );
      expect(chooseLyrics(_recognized, const [], null), isNull);
    });

    test('uses synced times that fit the recording', () {
      final synced = [
        for (var i = 0; i < _song.length; i++)
          TimedText(10000 + i * 5000, 10000 + i * 5000, _song[i]),
      ];
      // Needs five matched lines to trust the times: add more.
      final recognized = [
        ..._recognized,
        for (var i = 0; i < _song.length; i++)
          TimedText(30000 + i * 5000, 34000 + i * 5000, _song[i]),
      ];
      final allSynced = [
        ...synced,
        for (var i = 0; i < _song.length; i++)
          TimedText(30000 + i * 5000, 30000 + i * 5000, _song[i]),
      ];
      final choice = chooseLyrics(recognized, [
        _match(
          'Ngày Mai Em Đi',
          [..._song, ..._song],
          duration: const Duration(seconds: 61),
          synced: allSynced,
        ),
      ], const Duration(seconds: 60))!;
      expect(choice.synced, isTrue);
      expect(choice.lines.map((l) => l.start), allSynced.map((l) => l.start));
    });
  });

  group('findLyricsOnline', () {
    late Directory song;

    setUp(() {
      song = Directory.systemTemp.createTempSync('song-');
      File('${song.path}/lyrics.json').writeAsStringSync(
        jsonEncode([for (final l in _recognized) l.toJson()]),
      );
    });

    tearDown(() => song.deleteSync(recursive: true));

    test('shows fitting lyrics and remembers where they came from', () async {
      String? asked;
      final choice = await findLyricsOnline(
        song,
        'Ngày Mai Em Đi - Lê Hiếu「Official Lyric Video」',
        null,
        search: (title) async {
          asked = title;
          return [_match('Ngày Mai Em Đi', _song)];
        },
      );
      expect(asked, contains('Ngày Mai Em Đi'));
      expect(choice!.match.track, 'Ngày Mai Em Đi');
      expect((await readLyrics(song)).first.text, _song.first);
      final source = (await lyricsSource(song))!;
      expect(source.kind, LyricsKind.online);
      expect(source.track, 'Ngày Mai Em Đi');

      // Looked up once: a second call does not search again.
      var searched = false;
      await findLyricsOnline(
        song,
        'x',
        null,
        search: (_) async {
          searched = true;
          return [];
        },
      );
      expect(searched, isFalse);
    });

    test('remembers that nothing fitted and keeps recognized lyrics', () async {
      final choice = await findLyricsOnline(
        song,
        'Bài lạ',
        null,
        search: (_) async => [
          _match('Bài khác', ['Em ơi Hà Nội phố']),
        ],
      );
      expect(choice, isNull);
      expect((await lyricsSource(song))!.kind, LyricsKind.notFound);
      expect((await readLyrics(song)).first.text, _recognized.first.text);
    });

    test('keeps lyrics pasted before sources were recorded', () async {
      File('${song.path}/lyrics.txt').writeAsStringSync('Lời tự dán');
      var searched = false;
      await findLyricsOnline(
        song,
        'x',
        null,
        search: (_) async {
          searched = true;
          return [];
        },
      );
      expect(searched, isFalse);
      expect((await lyricsSource(song))!.kind, LyricsKind.pasted);
    });

    test('a network error leaves the song to be tried again', () async {
      await expectLater(
        findLyricsOnline(
          song,
          'x',
          null,
          search: (_) => throw StateError('mạng'),
        ),
        throwsStateError,
      );
      expect(await lyricsSource(song), isNull);
    });

    test('choosing recognized lyrics stops automatic lookups', () async {
      await findLyricsOnline(
        song,
        'Ngày Mai Em Đi',
        null,
        search: (_) async => [_match('Ngày Mai Em Đi', _song)],
      );
      await restoreRecognized(song);
      expect((await lyricsSource(song))!.kind, LyricsKind.recognized);
      expect((await readLyrics(song)).first.text, _recognized.first.text);
    });
  });
}
