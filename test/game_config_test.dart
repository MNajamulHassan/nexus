import 'package:flutter_test/flutter_test.dart';
import 'package:nexus/models/game_config.dart';

String? _validate({
  int match = GameConfig.defaultMatchDurationSeconds,
  int hiding = GameConfig.defaultHidingDurationSeconds,
  double radius = GameConfig.defaultCatchRadiusMeters,
  int interval = GameConfig.defaultRevealIntervalSeconds,
  int duration = GameConfig.defaultRevealDurationSeconds,
}) {
  return GameConfig.validateSettings(
    mode: GameMode.hideAndSeek,
    matchDurationSeconds: match,
    hidingDurationSeconds: hiding,
    catchRadiusMeters: radius,
    revealIntervalSeconds: interval,
    revealDurationSeconds: duration,
  );
}

void main() {
  test('defaults are valid', () {
    expect(_validate(), isNull);
  });

  test('timings must stay within the server-enforced bounds', () {
    expect(_validate(hiding: 5), contains('Hiding duration'));
    expect(_validate(hiding: 3601), contains('Hiding duration'));
    expect(_validate(match: 59), contains('Match duration'));
    expect(_validate(match: 14401), contains('Match duration'));
    expect(_validate(interval: 29), contains('Reveal interval'));
    expect(_validate(duration: 4), contains('Reveal duration'));
    expect(
      _validate(duration: 601, interval: 3600),
      contains('Reveal duration'),
    );
  });

  test('reveal duration must be shorter than the reveal interval', () {
    expect(_validate(interval: 60, duration: 60), contains('shorter'));
    expect(_validate(interval: 60, duration: 59), isNull);
  });

  test('catch radius bounds', () {
    expect(_validate(radius: 4.9), contains('Catch radius'));
    expect(_validate(radius: 100.1), contains('Catch radius'));
    expect(_validate(radius: double.nan), contains('number'));
  });

  test('null timing is rejected, not crashed on', () {
    expect(
      GameConfig.validateSettings(
        mode: GameMode.infected,
        matchDurationSeconds: null,
        hidingDurationSeconds: 60,
        catchRadiusMeters: 20,
        revealIntervalSeconds: 60,
        revealDurationSeconds: 10,
      ),
      contains('whole number'),
    );
  });
}
