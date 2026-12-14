import '../../core/maps/map_models.dart';
import '../../core/maps/polygon_service.dart';
import '../../models/game.dart';

/// The task zone the hider is standing in and has not finished yet, if any.
/// The server makes the real inside check; this only decides when to offer
/// the Start button.
GameZone? openTaskZoneAt(
  List<GameZone> zones,
  GeoPoint position,
  Set<String> finishedZoneIds,
) {
  for (final zone in zones) {
    if (zone.type == ZoneType.task &&
        !finishedZoneIds.contains(zone.id) &&
        PolygonService.containsPoint(zone.polygon.vertices, position)) {
      return zone;
    }
  }
  return null;
}

/// Completions in [fresh] that are not in [seenEventIds].
List<TaskCompletion> newCompletions(
  List<TaskCompletion> fresh,
  Set<String> seenEventIds,
) => [
  for (final c in fresh)
    if (!seenEventIds.contains(c.eventId)) c,
];
