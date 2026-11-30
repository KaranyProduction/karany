import 'package:flutter_test/flutter_test.dart';
import 'package:karaoke_anything/youtube.dart';
import 'package:karaoke_anything/youtube_search_screen.dart';

void main() {
  test('finds the link in text shared from the YouTube app', () {
    expect(
      findYoutubeLink('Mưa Tháng Sáu https://youtu.be/abcDEF12345?si=xyz'),
      'https://youtu.be/abcDEF12345?si=xyz',
    );
  });

  test('accepts the usual YouTube hosts', () {
    for (final link in [
      'https://www.youtube.com/watch?v=abcDEF12345',
      'https://m.youtube.com/watch?v=abcDEF12345&t=30',
      'https://music.youtube.com/watch?v=abcDEF12345',
      'https://youtube.com/shorts/abcDEF12345',
      'http://youtu.be/abcDEF12345',
    ]) {
      expect(findYoutubeLink(link), link);
      expect(isYoutubeLink(link), isTrue);
    }
  });

  test('ignores other sites and look-alike hosts', () {
    expect(findYoutubeLink('https://vimeo.com/123'), isNull);
    expect(findYoutubeLink('https://youtube.com.evil.example/watch'), isNull);
    expect(findYoutubeLink('no link here'), isNull);
    expect(isYoutubeLink('content://media/external/audio/media/1'), isFalse);
  });

  test('picks the YouTube link when the text has several', () {
    expect(
      findYoutubeLink('see https://example.com and https://youtu.be/x1'),
      'https://youtu.be/x1',
    );
  });

  test('adds the version word to the search once', () {
    expect(youtubeQuery('  thê   lương ', 'remix'), 'thê lương remix');
    expect(youtubeQuery('Thê Lương Remix', 'remix'), 'Thê Lương Remix');
    expect(youtubeQuery('thê lương', null), 'thê lương');
    expect(youtubeQuery('  ', 'live'), '');
    expect(youtubeQuery('thê lương', 'karaoke'), 'thê lương karaoke');
    expect(searchHints, contains('karaoke'));
  });

  test('shows view counts the Vietnamese way', () {
    expect(formatViews(-1), '');
    expect(formatViews(950), '950 lượt xem');
    expect(formatViews(1234), '1,2 N lượt xem');
    expect(formatViews(56000), '56 N lượt xem');
    expect(formatViews(1000000), '1 Tr lượt xem');
    expect(formatViews(23456789), '23 Tr lượt xem');
    expect(formatViews(2100000000), '2,1 T lượt xem');
  });

  test('tells karaoke videos by their title', () {
    expect(isKaraokeVideo('Thê Lương KARAOKE Tone Nam | Beat Chuẩn'), isTrue);
    expect(isKaraokeVideo('Karaoke Chúng Ta Của Hiện Tại'), isTrue);
    expect(isKaraokeVideo('Thê Lương (Minh Tường Remix)'), isFalse);
    expect(isKaraokeVideo('Thê Lương - Beat Không Lời'), isFalse);
  });
}
