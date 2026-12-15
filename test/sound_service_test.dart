import 'package:flutter_test/flutter_test.dart';
import 'package:nexus/core/audio/sound_service.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('sound toggle is restored and saved across launches', () async {
    SharedPreferences.setMockInitialValues({'sound_enabled': false});
    final sound = SoundService.instance;
    await sound.init();
    expect(sound.enabled.value, isFalse);

    sound.setEnabled(true);
    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getBool('sound_enabled'), isTrue);
  });
}
