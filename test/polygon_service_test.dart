import 'package:flutter_test/flutter_test.dart';
import 'package:nexus/core/maps/map_models.dart';
import 'package:nexus/core/maps/polygon_service.dart';

GeoPoint p(double x, double y) => GeoPoint(longitude: x, latitude: y);

void main() {
  test('square does not self-intersect', () {
    expect(
      PolygonService.selfIntersects([p(0, 0), p(1, 0), p(1, 1), p(0, 1)]),
      isFalse,
    );
  });

  test('bow-tie self-intersects', () {
    expect(
      PolygonService.selfIntersects([p(0, 0), p(1, 1), p(1, 0), p(0, 1)]),
      isTrue,
    );
  });

  test('triangle never self-intersects', () {
    expect(PolygonService.selfIntersects([p(0, 0), p(1, 0), p(0, 1)]), isFalse);
  });

  test('containsPoint finds inside and outside points', () {
    final square = [p(0, 0), p(2, 0), p(2, 2), p(0, 2)];
    expect(PolygonService.containsPoint(square, p(1, 1)), isTrue);
    expect(PolygonService.containsPoint(square, p(3, 1)), isFalse);
  });
}
