import 'package:flutter_test/flutter_test.dart';
import 'package:nexus/features/game_create/game_settings_form.dart';

void main() {
  test('formatSeconds reads naturally', () {
    expect(formatSeconds(45), '45s');
    expect(formatSeconds(1200), '20 min');
    expect(formatSeconds(150), '2 min 30s');
    expect(formatSeconds(5400), '1 h 30 min');
    expect(formatSeconds(3600), '1 h');
  });
}
