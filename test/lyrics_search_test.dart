import 'package:flutter_test/flutter_test.dart';
import 'package:karaoke_anything/lyrics_align.dart';
import 'package:karaoke_anything/lyrics_search.dart';

const _lyrics =
    'Sao không ôm anh như lần đầu tiên em đến\n'
    'Sao không hôn anh như ngày nào còn lưu luyến';

Map<String, Object?> _row(String track, String artist, {String? plain}) => {
  'trackName': track,
  'artistName': artist,
  'duration': 245.0,
  'plainLyrics': plain ?? _lyrics,
};

void main() {
  group('lyricsQueries', () {
    test('drops remix wording, brackets and channel noise', () {
      expect(
        lyricsQueries('Hoa Cưới (DJ Bibo Remix) - Đạt Long Vinh | Nhạc Hot'),
        ['hoa cưới đạt long vinh', 'hoa cưới', 'đạt long vinh'],
      );
      expect(lyricsQueries('LẠC TRÔI (TRIPLE D REMIX) | 360 DEGREE MV'), [
        'lạc trôi',
      ]);
      expect(
        lyricsQueries('Kẹo Bông Gòn - H2K ft. Trunky「Cukak Remix」/ Audio'),
        ['kẹo bông gòn h2k trunky', 'kẹo bông gòn', 'h2k trunky'],
      );
    });

    test('handles speed up versions, file names and decomposed accents', () {
      expect(lyricsQueries('See Tình (Speed Up Version)'), ['see tình']);
      expect(lyricsQueries('Cắt Đôi Nỗi Sầu remix vinahouse.mp3'), [
        'cắt đôi nỗi sầu',
      ]);
    });

    test('drops "official music video"', () {
      expect(
        lyricsQueries(
          'TĂNG DUY TÂN - CẮT ĐÔI NỖI SẦU ( ft DRUM7 ) official music video',
        ),
        ['tăng duy tân cắt đôi nỗi sầu', 'tăng duy tân', 'cắt đôi nỗi sầu'],
      );
    });

    test('tries the pieces between commas and colons', () {
      expect(
        lyricsQueries(
          'TRỐNG CƠM, Dân ca quan họ Bắc Ninh | Acoustic A cappella Cover',
        ),
        [
          'trống cơm dân ca quan họ bắc ninh',
          'trống cơm',
          'dân ca quan họ bắc ninh',
        ],
      );
      expect(lyricsQueries('Karaoke: Trống Cơm - Như Quỳnh ft. Thanh Trúc'), [
        'trống cơm như quỳnh thanh trúc',
        'trống cơm',
        'như quỳnh thanh trúc',
      ]);
    });

    test('keeps words that only contain version words', () {
      // "Hot" and "house" are dropped as whole words only.
      expect(lyricsQueries('Hotel Ánh Trăng'), ['hotel ánh trăng']);
    });
  });

  group('parseLyricsResults', () {
    test('puts original recordings before remixes', () {
      final matches = parseLyricsResults([
        _row('Ngày Mai Em Đi (Remix)', 'Lê Hiếu'),
        _row('Ngày Mai Em Đi', 'Lê Hiếu'),
      ]);
      expect(matches.map((m) => m.track), [
        'Ngày Mai Em Đi',
        'Ngày Mai Em Đi (Remix)',
      ]);
      expect(matches.first.duration, const Duration(seconds: 245));
    });

    test('drops entries without lyrics and repeats of one song', () {
      final matches = parseLyricsResults([
        _row('Ngày Mai Em Đi', 'Lê Hiếu'),
        _row('NGÀY MAI EM ĐI', 'Le Hieu'),
        _row('Instrumental', 'Ai đó', plain: ''),
      ]);
      expect(matches, hasLength(1));
    });

    test('keeps synced lines and knows which recordings they fit', () {
      final match = parseLyricsResults([
        {
          ..._row('Ngày Mai Em Đi', 'Lê Hiếu'),
          'syncedLyrics':
              '[00:25.39] Sao không ôm anh như lần đầu tiên em đến\n'
              '[00:29.09] Sao không hôn anh như ngày nào còn lưu luyến',
        },
      ]).single;
      expect(match.synced.map((l) => l.start), [25390, 29090]);
      expect(match.fits(const Duration(seconds: 247)), isTrue);
      expect(match.fits(const Duration(seconds: 260)), isFalse);
      expect(match.fits(null), isFalse);
    });

    test('falls back to timed lyrics without their time tags', () {
      final matches = parseLyricsResults([
        {
          ..._row('Ngày Mai Em Đi', 'Lê Hiếu', plain: ''),
          'syncedLyrics':
              '[00:25.39] Sao không ôm anh như lần đầu tiên em đến\n'
              '[00:29.09] Sao không hôn anh như ngày nào còn lưu luyến',
        },
      ]);
      expect(matches.single.lyrics, _lyrics);
    });
  });

  test('drops ad-libs nobody sang that would only flash by', () {
    // "Yeah no no no" is written between two sung lines with no time for it.
    const match = LyricsMatch(
      track: 'Ngày Mai Em Đi',
      artist: 'Lê Hiếu',
      duration: Duration(minutes: 4),
      lyrics:
          'Sao không ôm anh như lần đầu tiên em đến\n'
          'Yeah no no no\n'
          'Sao không hôn anh như ngày nào còn lưu luyến',
    );
    const recognized = [
      TimedText(10000, 14000, 'sao không ôm anh như lần đầu tiên em đến'),
      TimedText(14000, 18000, 'sao không hôn anh như ngày nào còn lưu luyến'),
    ];
    final choice = timeLyrics(recognized, match, null);
    expect(choice.lines.map((l) => l.text), [
      'Sao không ôm anh như lần đầu tiên em đến',
      'Sao không hôn anh như ngày nào còn lưu luyến',
    ]);
    expect(choice.heard, [1.0, 1.0]);
  });

  group('chooseEarlyLyrics', () {
    const song = [
      'Chẳng giữ những lời hứa',
      'Lúc xưa từng hẹn thề',
      'Đón đưa cùng người về',
      'Những nơi mà ta êm ấm',
      'Lời chia tay em nói',
      'Thế thôi đành ngậm ngùi',
      'Lẻ loi nhìn người yên vui cùng ai',
      'Ngồi ôm bao nỗi nhớ',
      'Ngẩn ngơ vẫn đợi chờ',
      'Giấc mơ lụi tàn',
      'Để con tim lặng im vỡ nát',
      'Giờ hai ta hai hướng',
    ];
    final match = LyricsMatch(
      track: 'Tình Ta Hai Ngã',
      artist: 'Aki Khoa',
      duration: const Duration(minutes: 6),
      lyrics: song.join('\n'),
    );
    const other = LyricsMatch(
      track: 'Ngày Mai Em Đi',
      artist: 'Lê Hiếu',
      duration: Duration(minutes: 4),
      lyrics: _lyrics,
    );
    // The first [count] lines as heard, the first word of each misheard.
    List<TimedText> heard(int count) => [
      for (var i = 0; i < count; i++)
        TimedText(
          30000 + i * 4000,
          33000 + i * 4000,
          song[i].replaceFirst(RegExp(r'^\S+'), 'trong').toUpperCase(),
        ),
    ];

    test('waits for enough recognized words', () {
      // Three lines, 15 syllables: other lyrics often fit that many.
      expect(chooseEarlyLyrics(heard(3), [match, other]), isNull);
    });

    test('shows the real words of the lines heard so far', () {
      final choice = chooseEarlyLyrics(heard(9), [other, match])!;
      expect(choice.match.track, 'Tình Ta Hai Ngã');
      expect(choice.lines.first.text, 'Chẳng giữ những lời hứa');
      expect(choice.lines.first.start, closeTo(30000, 500));
      // Nothing past what was recognized.
      expect(choice.lines.map((l) => l.text), song.take(9));
    });

    test('keeps recognized lines when no lyrics fit', () {
      expect(chooseEarlyLyrics(heard(9), [other]), isNull);
    });
  });
}
