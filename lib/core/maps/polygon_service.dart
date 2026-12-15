import 'package:mapbox_maps_flutter/mapbox_maps_flutter.dart';

import 'map_models.dart';

abstract final class PolygonService {
  static const minVertices = 3;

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

    for (var index = 0; index < restrictedZones.length; index++) {
      final zone = restrictedZones[index];
      if (!canComplete(zone.vertices)) {
        return 'Restricted zone ${index + 1} needs at least $minVertices points.';
      }
      if (_hasDuplicateConsecutive(zone.vertices)) {
        return 'Restricted zone ${index + 1} has duplicate consecutive points.';
      }
      if (selfIntersects(zone.vertices)) {
        return 'Restricted zone ${index + 1} edges cross each other.';
      }

      final restrictedPolygon = toPolygon(zone.vertices);
      if (restrictedPolygon == null) {
        return 'Restricted zone ${index + 1} has invalid geometry.';
      }

      try {
        if (!booleanContains(playablePolygon, restrictedPolygon)) {
          return 'Restricted zone ${index + 1} must sit inside the playable area.';
        }
      } catch (_) {
        return 'Could not validate that restricted zone ${index + 1} is inside the playable area.';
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

/// Outer rings of a GeoJSON Polygon or MultiPolygon, without the closing
/// point. Anything else gives nothing.
List<List<GeoPoint>> buildingOutlines(Object? geometry) {
  if (geometry is! Map) {
    return const [];
  }
  final coordinates = geometry['coordinates'];
  final polygons = switch (geometry['type']) {
    'Polygon' => [coordinates],
    'MultiPolygon' => coordinates as List,
    _ => const [],
  };
  final outlines = <List<GeoPoint>>[];
  for (final polygon in polygons) {
    final ring = [
      for (final pair in (polygon as List).first as List)
        GeoPoint(
          longitude: ((pair as List)[0] as num).toDouble(),
          latitude: (pair[1] as num).toDouble(),
        ),
    ];
    if (ring.length > 1 &&
        ring.first.longitude == ring.last.longitude &&
        ring.first.latitude == ring.last.latitude) {
      ring.removeLast();
    }
    if (ring.length >= 3) {
      outlines.add(ring);
    }
  }
  return outlines;
}
