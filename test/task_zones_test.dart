import 'package:flutter_test/flutter_test.dart';
import 'package:nexus/core/maps/map_models.dart';
import 'package:nexus/core/maps/polygon_service.dart';
import 'package:nexus/features/match/task_zones.dart';
import 'package:nexus/models/game.dart';

MapPolygon square(String id, double min, double max) => MapPolygon(
  id: id,
  vertices: [
    GeoPoint(longitude: min, latitude: min),
    GeoPoint(longitude: max, latitude: min),
    GeoPoint(longitude: max, latitude: max),
    GeoPoint(longitude: min, latitude: max),
  ],
);

GameZone zone(String id, ZoneType type, double min, double max) =>
    GameZone(id: id, type: type, polygon: square(id, min, max));

TaskCompletion done(String eventId) => TaskCompletion(
  eventId: eventId,
  playerId: 'p',
  zoneId: 'z',
  zoneName: null,
);

void main() {
  const inside = GeoPoint(longitude: 0.5, latitude: 0.5);
  final zones = [
    zone('play', ZoneType.playable, -1, 2),
    zone('task', ZoneType.task, 0, 1),
  ];

  test('offers the task zone the hider stands in', () {
    expect(openTaskZoneAt(zones, inside, {})?.id, 'task');
  });

  test('no offer outside, or once the task is finished', () {
    const outside = GeoPoint(longitude: 1.5, latitude: 1.5);
    expect(openTaskZoneAt(zones, outside, {}), isNull);
    expect(openTaskZoneAt(zones, inside, {'task'}), isNull);
  });

  test('only unseen completions are new', () {
    final fresh = newCompletions([done('a'), done('b')], {'a'});
    expect(fresh.map((c) => c.eventId), ['b']);
  });

  test('a task zone must sit inside the play area', () {
    final playable = square('play', 0, 1);
    expect(
      PolygonService.validateForConfirm(
        playable: playable,
        restrictedZones: const [],
        taskZones: [square('t', 0.2, 0.4)],
      ),
      isNull,
    );
    expect(
      PolygonService.validateForConfirm(
        playable: playable,
        restrictedZones: const [],
        taskZones: [square('t', 0.5, 1.5)],
      ),
      'Task zone 1 must sit inside the playable area.',
    );
  });
}
