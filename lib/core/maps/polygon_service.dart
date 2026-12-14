import 'package:mapbox_maps_flutter/mapbox_maps_flutter.dart';

import 'map_models.dart';

abstract final class PolygonService {
  static const minVertices = 3;
  static const maxTaskZones = 10;

  static bool canComplete(List<GeoPoint> vertices) {
    return vertices.length >= minVertices;
  }

  static List<GeoPoint> closedRing(List<GeoPoint> vertices) {
    if (vertices.isEmpty) {
      return const [];
    }
    final first = vertices.first;
    final last = vertices.last;
    if (first.longitude == last.longitude && first.latitude == last.latitude) {
      return List<GeoPoint>.from(vertices);
    }
    return [...vertices, first];
  }

  static Position toPosition(GeoPoint point) {
    return Position(point.longitude, point.latitude);
  }

  static Point toPoint(GeoPoint point) {
    return Point(coordinates: toPosition(point));
  }

  static LineString? toLineString(List<GeoPoint> vertices) {
    if (vertices.length < 2) {
      return null;
    }
    return LineString(
      coordinates: [for (final vertex in vertices) toPosition(vertex)],
    );
  }

  static Polygon? toPolygon(List<GeoPoint> vertices) {
    if (!canComplete(vertices)) {
      return null;
    }
    return Polygon(
      coordinates: [
        [for (final vertex in closedRing(vertices)) toPosition(vertex)],
      ],
    );
  }

  /// GeoJSON Polygon, longitude then latitude, closed ring.
  static Map<String, dynamic> toGeoJsonPolygon(List<GeoPoint> vertices) {
    return {
      'type': 'Polygon',
      'coordinates': [
        [
          for (final vertex in closedRing(vertices))
            [vertex.longitude, vertex.latitude],
        ],
      ],
    };
  }

  /// Returns a human-readable error, or null when the draft can be confirmed.
  /// Ray-casting point-in-polygon test on an unclosed ring.
  static bool containsPoint(List<GeoPoint> ring, GeoPoint point) {
    var inside = false;
    for (var i = 0, j = ring.length - 1; i < ring.length; j = i++) {
      final a = ring[i];
      final b = ring[j];
      if ((a.latitude > point.latitude) != (b.latitude > point.latitude) &&
          point.longitude <
              (b.longitude - a.longitude) *
                      (point.latitude - a.latitude) /
                      (b.latitude - a.latitude) +
                  a.longitude) {
        inside = !inside;
      }
    }
    return inside;
  }

  /// True if any two non-adjacent edges of the closed ring cross (the
  /// server's ST_IsValid would reject it).
  static bool selfIntersects(List<GeoPoint> ring) {
    final n = ring.length;
    double cross(GeoPoint o, GeoPoint a, GeoPoint b) =>
        (a.longitude - o.longitude) * (b.latitude - o.latitude) -
        (a.latitude - o.latitude) * (b.longitude - o.longitude);
    bool crosses(GeoPoint a, GeoPoint b, GeoPoint c, GeoPoint d) =>
        cross(a, b, c) * cross(a, b, d) < 0 &&
        cross(c, d, a) * cross(c, d, b) < 0;
    for (var i = 0; i < n; i++) {
      for (var j = i + 2; j < n; j++) {
        if (i == 0 && j == n - 1) {
          continue; // Edges sharing the closing vertex.
        }
        if (crosses(ring[i], ring[(i + 1) % n], ring[j], ring[(j + 1) % n])) {
          return true;
        }
      }
    }
    return false;
  }

  static String? validateForConfirm({
    required MapPolygon? playable,
    required List<MapPolygon> restrictedZones,
    List<MapPolygon> taskZones = const [],
  }) {
    if (playable == null || !canComplete(playable.vertices)) {
      return 'Confirm Area needs a playable polygon with at least $minVertices points.';
    }

    if (_hasDuplicateConsecutive(playable.vertices)) {
      return 'Playable area has duplicate consecutive points.';
    }
    if (selfIntersects(playable.vertices)) {
      return 'Playable area edges cross each other. Move a point to untangle it.';
    }

    final playablePolygon = toPolygon(playable.vertices);
    if (playablePolygon == null) {
      return 'Playable area geometry is invalid.';
    }

    // Mirrors the server cap in replace_game_zones.
    if (taskZones.length > maxTaskZones) {
      return 'A match can have at most $maxTaskZones task zones.';
    }

    final innerZones = [
      for (var i = 0; i < restrictedZones.length; i++)
        ('Restricted zone ${i + 1}', restrictedZones[i]),
      for (var i = 0; i < taskZones.length; i++)
        ('Task zone ${i + 1}', taskZones[i]),
    ];
    for (final (label, zone) in innerZones) {
      if (!canComplete(zone.vertices)) {
        return '$label needs at least $minVertices points.';
      }
      if (_hasDuplicateConsecutive(zone.vertices)) {
        return '$label has duplicate consecutive points.';
      }
      if (selfIntersects(zone.vertices)) {
        return '$label edges cross each other.';
      }

      final innerPolygon = toPolygon(zone.vertices);
      if (innerPolygon == null) {
        return '$label has invalid geometry.';
      }

      try {
        if (!booleanContains(playablePolygon, innerPolygon)) {
          return '$label must sit inside the playable area.';
        }
      } catch (_) {
        return 'Could not validate that ${label.toLowerCase()} is inside the playable area.';
      }
    }

    return null;
  }

  static bool _hasDuplicateConsecutive(List<GeoPoint> vertices) {
    for (var i = 1; i < vertices.length; i++) {
      final previous = vertices[i - 1];
      final current = vertices[i];
      if (previous.longitude == current.longitude &&
          previous.latitude == current.latitude) {
        return true;
      }
    }
    return false;
  }
}
