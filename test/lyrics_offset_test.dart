import 'package:flutter_test/flutter_test.dart';
import 'package:karaoke_anything/karaoke_screen.dart';

void main() {
  test('writes offsets as Vietnamese seconds', () {
    expect(formatSeconds(250), '0,25');
    expect(formatSeconds(-500), '0,5');
    expect(formatSeconds(1000), '1');
    expect(formatSeconds(1750), '1,75');
    expect(formatSeconds(10000), '10');
  });
}
