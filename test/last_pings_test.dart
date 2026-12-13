import 'package:flutter_test/flutter_test.dart';
import 'package:nexus/features/match/last_pings.dart';
import 'package:nexus/models/game.dart';

HiderSighting _s(String id, double lat) => HiderSighting(
  playerId: id,
  latitude: lat,
  longitude: 0,
  accuracyMeters: 10,
  clientTimestamp: DateTime.utc(2026),
);

void main() {
  final t0 = DateTime.utc(2026, 12, 13, 12);
  const maxAge = Duration(seconds: 60);

  test('keeps a ping after the reveal ends, until it is too old', () {
    var pings = updateLastPings({}, [_s('a', 1)], t0, {'a'}, maxAge);
    pings = updateLastPings(pings, [], t0.add(const Duration(seconds: 30)), {
      'a',
    }, maxAge);
    expect(pings['a']?.ageSeconds(t0.add(const Duration(seconds: 30))), 30);
    pings = updateLastPings(pings, [], t0.add(const Duration(seconds: 61)), {
      'a',
    }, maxAge);
    expect(pings, isEmpty);
  });

  test('a new sighting replaces the old ping', () {
    var pings = updateLastPings({}, [_s('a', 1)], t0, {'a'}, maxAge);
    final later = t0.add(const Duration(seconds: 50));
    pings = updateLastPings(pings, [_s('a', 2)], later, {'a'}, maxAge);
    expect(pings['a']!.sighting.latitude, 2);
    expect(pings['a']!.ageSeconds(later), 0);
  });

  test('drops hiders that are no longer active', () {
    var pings = updateLastPings(
      {},
      [_s('a', 1), _s('b', 1)],
      t0,
      {'a', 'b'},
      maxAge,
    );
    pings = updateLastPings(pings, [], t0, {'b'}, maxAge);
    expect(pings.keys, ['b']);
    pings = updateLastPings(pings, [_s('c', 1)], t0, {'b'}, maxAge);
    expect(pings.keys, ['b']);
  });
}
