/// Geographic point stored in GeoJSON / Mapbox order: longitude, then latitude.
class GeoPoint {
  const GeoPoint({required this.longitude, required this.latitude});

  final double longitude;
  final double latitude;

  @override
  String toString() =>
      '${longitude.toStringAsFixed(6)}, ${latitude.toStringAsFixed(6)}';
}

enum ZoneType { playable, restricted, task }

class MapPolygon {
  const MapPolygon({required this.id, required this.vertices});

  final String id;

  /// Unclosed ring. GeoJSON close-ring is produced by [PolygonService].
  final List<GeoPoint> vertices;
}

class GameZone {
  const GameZone({
    required this.id,
    required this.type,
    required this.polygon,
    this.name,
    this.color,
    this.kind = 'hold',
  });

  final String id;
  final ZoneType type;
  final MapPolygon polygon;
  final String? name;

  /// 'red' (seekers see it too) or 'green' (hiders only), for task zones.
  final String? color;

  /// Task type: 'hold' (stay 20 s), or a 'wires' / 'sort' minigame.
  final String kind;

  bool get isRedTask => type == ZoneType.task && color == 'red';
}

class MapEditorResult {
  const MapEditorResult({
    required this.playable,
    required this.restrictedZones,
    this.buildings = const [],
  });

  final GameZone playable;
  final List<GameZone> restrictedZones;

  /// Building outlines near the play area, so the server keeps task zones
  /// reachable from outside.
  final List<List<GeoPoint>> buildings;
}

enum MapEditorMode { view, drawPlayableArea, drawRestrictedArea }
