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
}
