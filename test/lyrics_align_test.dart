import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:karaoke_anything/lyrics_align.dart';
import 'package:karaoke_anything/lyrics_store.dart';
import 'package:karaoke_anything/youtube.dart';

List<String> exact(String text) => [for (final s in syllables(text)) s.exact];

void main() {
  group('syllables', () {
    test('match whether accents are precomposed or typed separately', () {
      // "Người" precomposed, and with the hook and grave typed as marks.
      const composed = 'Ng\u01b0\u1eddi';
      const decomposed = 'Ngu\u031b\u01a1\u0300i';
      expect(exact(composed), exact(decomposed));
      expect(exact('ĐẮM SAY, đắm say!'), exact('đắm say đắm say'));
    });

    test('loose form drops tones, vowel marks and the đ stroke', () {
      expect([for (final s in syllables('Đường về')) s.loose], ['duong', 've']);
      expect(exact('ma'), isNot(exact('mà')));
    });
  });

  test('composeLowercase joins letters with their marks like NFC', () {
    // "See Tình" as YouTube sends it: i followed by a combining grave.
    expect(composeLowercase('See Ti\u0300nh'), 'see tình');
    // A precomposed vowel with a separate tone mark: â + grave = ầ.
    expect(composeLowercase('\u00e2\u0300'), '\u1ea7');
    expect(composeLowercase('ĐẮM SAY'), 'đắm say');
  });

  test('lyricLines drops section labels and blank lines', () {
    expect(lyricLines('[Verse 1]\nEm ơi\n\n(Điệp khúc)\nĐK:\nAnh về đây\n'), [
      'Em ơi',
      'Anh về đây',
    ]);
  });

  group('alignLyrics', () {
    test('times each lyric line from the words recognition got right', () {
      // Two phrases with some misheard words.
      final recognized = [
        const TimedText(10000, 14000, 'sao không ủng anh như lần đầu'),
        const TimedText(20000, 24000, 'mâu mất em sao hôm nay muốn phiền'),
      ];
      final aligned = alignLyrics(recognized, [
        'Sao không ôm anh như lần đầu',
        'Màu mắt em sao hôm nay muộn phiền',
      ]);
      expect(aligned.lines.map((l) => l.text), [
        'Sao không ôm anh như lần đầu',
        'Màu mắt em sao hôm nay muộn phiền',
      ]);
      expect(aligned.lines[0].start, closeTo(10000, 300));
      expect(aligned.lines[1].start, closeTo(20000, 1200));
      expect(aligned.lines[0].end, lessThanOrEqualTo(aligned.lines[1].start));
      expect(aligned.matched, greaterThan(0.6));
    });

    test('ignores text Whisper invents before and after the song', () {
      final recognized = [
        const TimedText(0, 3000, 'hãy subscribe cho kênh'),
        const TimedText(30000, 33000, 'giờ tôi lại lang thang'),
        const TimedText(200000, 203000, 'cảm ơn các bạn đã xem'),
      ];
      final aligned = alignLyrics(recognized, ['Giờ tôi lại lang thang']);
      expect(aligned.lines.single.start, 30000);
      expect(aligned.matched, 1);
    });

    test('keeps a line next to its matched words across a long break', () {
      final recognized = [
        const TimedText(10000, 12000, 'một hai ba bốn'),
        // 30 s instrumental break.
        const TimedText(42000, 44000, 'năm sáu bảy tám'),
      ];
      final aligned = alignLyrics(recognized, [
        'một hai ba bốn',
        'xyz năm sáu bảy tám',
      ]);
      // "xyz" was not heard; it sits just before "năm", not mid-break.
      expect(aligned.lines[1].start, greaterThan(40000));
    });

    test('shows a chorus written once each time it is sung', () {
      final recognized = [
        const TimedText(10000, 13000, 'em ơi em đi đâu'),
        const TimedText(20000, 23000, 'trời mưa rơi rơi mãi'),
        const TimedText(30000, 33000, 'nắng lên rồi anh ơi'),
        // The chorus again.
        const TimedText(40000, 43000, 'trời mưa rơi rơi mãi'),
      ];
      final aligned = alignLyrics(recognized, [
        'Em ơi em đi đâu',
        'Trời mưa rơi rơi mãi',
        'Nắng lên rồi anh ơi',
      ]);
      expect(aligned.lines.map((l) => l.text), [
        'Em ơi em đi đâu',
        'Trời mưa rơi rơi mãi',
        'Nắng lên rồi anh ơi',
        'Trời mưa rơi rơi mãi',
      ]);
      expect(aligned.lines.last.start, 40000);
    });

    test('does not skip lines that were sung but misheard', () {
      final recognized = [
        const TimedText(10000, 13000, 'một hai ba bốn'),
        const TimedText(14000, 17000, 'xx yy zz ww'),
        const TimedText(18000, 21000, 'chín mười mười một'),
      ];
      final aligned = alignLyrics(recognized, [
        'một hai ba bốn',
        'năm sáu bảy tám',
        'chín mười mười một',
      ]);
      expect(aligned.lines, hasLength(3));
      expect(aligned.lines[1].start, closeTo(14000, 1000));
    });

    test('uses word times from the recognizer when it gives them', () {
      // An 8 s phrase whose second line starts late, at 15 s.
      final recognized = [
        const TimedText(10000, 18000, 'một hai ba bốn năm sáu', [
          (10000, 'một'),
          (10400, 'hai'),
          (10800, 'ba'),
          (15000, 'bốn'),
          (15400, 'năm'),
          (15800, 'sáu'),
        ]),
      ];
      final aligned = alignLyrics(recognized, ['một hai ba', 'bốn năm sáu']);
      expect(aligned.lines[1].start, 15000);
      // Spread evenly instead, the line would start at 14 s.
      final even = alignLyrics(
        [const TimedText(10000, 18000, 'một hai ba bốn năm sáu')],
        ['một hai ba', 'bốn năm sáu'],
      );
      expect(even.lines[1].start, 14000);
    });

    test('word times survive a round trip through JSON', () {
      const line = TimedText(0, 900, 'xin chào', [(0, 'xin'), (450, 'chào')]);
      final copy = TimedText.fromJson(
        jsonDecode(jsonEncode(line.toJson())) as Map<String, Object?>,
      );
      expect(copy.words, line.words);
    });

    test('reports a low match for lyrics of another song', () {
      final aligned = alignLyrics(
        [const TimedText(0, 4000, 'một hai ba bốn năm sáu')],
        ['hoàn toàn khác biệt chẳng liên quan'],
      );
      expect(aligned.matched, lessThan(0.1));
      expect(aligned.lines, hasLength(1));
    });
  });

  group('fitSyncedLyrics', () {
    // Eight lines, each recognized at 10 s + 5 s per line, with one word off.
    final words = [
      'một hai ba bốn năm',
      'sáu bảy tám chín mười',
      'trời xanh mây trắng bay',
      'em đi qua phố cũ',
      'nắng vàng rơi trên vai',
      'gió thổi qua hàng cây',
      'anh chờ em mỗi ngày',
      'hẹn gặp lại ngày mai',
    ];
    final recognized = [
      for (var i = 0; i < words.length; i++)
        TimedText(
          10000 + i * 5000,
          13000 + i * 5000,
          words[i].replaceFirst(RegExp(r'^\S+'), 'xx'),
        ),
    ];
    List<TimedText> synced(int shift, {int jitter = 0}) => [
      for (var i = 0; i < words.length; i++)
        TimedText(
          10000 + i * 5000 + shift + (i.isEven ? jitter : -jitter),
          0,
          words[i],
        ),
    ];

    test('uses synced times made for this recording as they are', () {
      final fit = fitSyncedLyrics(recognized, synced(300))!;
      // A 0.3 s difference is alignment noise, not a different intro.
      expect(fit.offset, 0);
      expect(fit.lines.first.start, 10300);
      expect(fit.lines.map((l) => l.text), words);
    });

    test('shifts synced times made for a version with another intro', () {
      final fit = fitSyncedLyrics(recognized, synced(-7000))!;
      expect(fit.offset, closeTo(7000, 600));
      expect(fit.lines.first.start, closeTo(10000, 600));
    });

    test('rejects synced times of another arrangement', () {
      expect(fitSyncedLyrics(recognized, synced(0, jitter: 4000)), isNull);
    });

    test('moves a line set long before anyone sings up to the next line', () {
      // As an LRCLIB entry with its first line at 0:01, 30 s before singing.
      final wrong = synced(0);
      wrong[0] = TimedText(1000, 0, words[0]);
      final fit = fitSyncedLyrics(recognized, wrong)!;
      expect(fit.lines.first.start, inInclusiveRange(10000, 15000 - 1500));
      expect(fit.lines[1].start, 15000);
    });

    test('moves a line nobody sang at its time up to the next line', () {
      // An intro line no one sings in this recording, set in the intro.
      final lines = [TimedText(1000, 0, 'la la hu hu ho'), ...synced(0)];
      final fit = fitSyncedLyrics(recognized, lines)!;
      expect(fit.lines.first.text, 'la la hu hu ho');
      expect(fit.lines.first.start, greaterThan(5000));
      expect(fit.lines.first.start, lessThan(10000));
      expect(fit.lines[1].start, 10000);
    });

    test('rejects when too few lines were recognized to check', () {
      expect(fitSyncedLyrics(recognized.sublist(0, 2), synced(0)), isNull);
    });
  });

  test('pasted lyrics can be saved and undone', () async {
    final song = Directory.systemTemp.createTempSync('song-');
    addTearDown(() => song.deleteSync(recursive: true));
    const recognized = [TimedText(1000, 3000, 'xin chao viet nam')];
    File(
      '${song.path}/lyrics.json',
    ).writeAsStringSync(jsonEncode([for (final l in recognized) l.toJson()]));

    final aligned = await alignPasted(song, 'Xin chào Việt Nam');
    await savePasted(song, 'Xin chào Việt Nam', aligned.lines);
    expect((await readLyrics(song)).single.text, 'Xin chào Việt Nam');
    expect(await pastedLyrics(song), 'Xin chào Việt Nam');

    // Aligning again uses the original recognition, not the pasted text.
    final again = await alignPasted(song, 'Xin chào Việt Nam');
    expect(again.lines.single.start, 1000);

    await restoreRecognized(song);
    expect((await readLyrics(song)).single.text, 'xin chao viet nam');
    expect(await pastedLyrics(song), isNull);
  });

  group('lyricsFromDescription', () {
    test('keeps the lyrics block and drops links and credits', () {
      const description = '''
Nghe nhạc tại: https://example.com/song
Sáng tác: Nguyễn Văn A
#vpop #ballad

Sao không ôm anh như lần đầu tiên em đến
Sao không hôn anh như ngày nào còn lưu luyến

Mai em ra đi ngôi nhà này hoang vu lắm
Ngày mai em đi biết đâu em còn quay về

Liên hệ booking: 0900 000 000
''';
      expect(
        lyricsFromDescription(description),
        'Sao không ôm anh như lần đầu tiên em đến\n'
        'Sao không hôn anh như ngày nào còn lưu luyến\n'
        '\n'
        'Mai em ra đi ngôi nhà này hoang vu lắm\n'
        'Ngày mai em đi biết đâu em còn quay về',
      );
    });

    test('returns null when there are no lyrics', () {
      expect(
        lyricsFromDescription('Official MV\nhttps://x.y\nSubscribe nhé'),
        isNull,
      );
    });
  });

  group('tooShortToBeSung', () {
    test('drops one or two syllables heard in an intro', () {
      expect(tooShortToBeSung(''), isTrue);
      expect(tooShortToBeSung('Hứa'), isTrue);
      expect(tooShortToBeSung('Ôi, rồi!'), isTrue);
    });

    test('keeps real lines', () {
      expect(tooShortToBeSung('Anh ơi anh à'), isFalse);
      expect(tooShortToBeSung('Đầu tư được'), isFalse);
    });
  });

  group('times typed into lyrics', () {
    test('are dropped from plain lyrics', () {
      expect(
        lyricLines(
          '00:00.00 Chẳng giữ những lời hứa\n00:05.00 Lúc xưa từng '
          'hẹn thề\n[01:02] (01:03.5) Giấc mơ lụi tàn',
        ),
        ['Chẳng giữ những lời hứa', 'Lúc xưa từng hẹn thề', 'Giấc mơ lụi tàn'],
      );
    });

    test('are dropped from synced lyrics', () {
      expect(
        parseLrc('[00:36.29] 00:05.00 Lúc xưa từng hẹn thề').single.text,
        'Lúc xưa từng hẹn thề',
      );
    });

    test('leave times that are sung alone', () {
      expect(lyricLines('Hẹn em lúc 7:30 tối nay'), [
        'Hẹn em lúc 7:30 tối nay',
      ]);
    });
  });
}
