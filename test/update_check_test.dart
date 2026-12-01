import 'package:flutter_test/flutter_test.dart';
import 'package:karaoke_anything/update_check.dart';

void main() {
  test('compares versions part by part, not as text', () {
    expect(isNewerVersion('1.0.7', '1.0.6'), isTrue);
    expect(isNewerVersion('1.0.10', '1.0.9'), isTrue);
    expect(isNewerVersion('v1.1.0', '1.0.12'), isTrue);
    expect(isNewerVersion('1.0.6', '1.0.6'), isFalse);
    expect(isNewerVersion('1.0.5', '1.0.6'), isFalse);
    expect(isNewerVersion('1.0.6+7', '1.0.6'), isFalse);
  });

  test('finds the APK of a release and its SHA-256', () {
    final release = {
      'tag_name': 'v1.0.12',
      'assets': [
        {'name': 'notes.txt', 'browser_download_url': 'https://x/notes.txt'},
        {
          'name': 'karany.apk',
          'browser_download_url': 'https://x/karany.apk',
          'url': 'https://api/assets/1',
          'digest': 'sha256:e267',
        },
      ],
    };
    expect(releaseApk(release), {
      'apk': 'https://x/karany.apk',
      'asset': 'https://api/assets/1',
      'sha256': 'e267',
    });
    expect(releaseApk({'assets': []}), isEmpty);
  });
}
