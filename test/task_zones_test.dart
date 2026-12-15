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

  test('building outlines: outer rings only, closing point dropped', () {
    final polygon = {
      'type': 'Polygon',
      'coordinates': [
        [
          [0, 0],
          [1, 0],
          [1, 1],
          [0, 0],
        ],
        [
          [0.2, 0.2],
          [0.3, 0.2],
          [0.3, 0.3],
          [0.2, 0.2],
        ],
      ],
    };
    final multi = {
      'type': 'MultiPolygon',
      'coordinates': [
        [
          [
            [0, 0],
            [1, 0],
            [1, 1],
            [0, 0],
          ],
        ],
        [
          [
            [5, 5],
            [6, 5],
            [6, 6],
            [5, 5],
          ],
        ],
      ],
    };
    expect(buildingOutlines(polygon), hasLength(1));
    expect(buildingOutlines(polygon).single, hasLength(3));
    expect(buildingOutlines(multi), hasLength(2));
    expect(
      buildingOutlines({
        'type': 'Point',
        'coordinates': [0, 0],
      }),
      isEmpty,
    );
    expect(buildingOutlines(null), isEmpty);
  });
}
