import 'package:mapbox_maps_flutter/mapbox_maps_flutter.dart';

abstract final class MapStyleService {
  static const satellite = MapboxStyles.SATELLITE;

  /// Bright street map for the map editor: parks, paths, buildings and
  /// labels stay readable while the host picks where to play (satellite
  /// imagery was too dark to judge). Keep this the one place that picks the
  /// editor's style; it must keep the `composite` source with a `building`
  /// layer, which the editor reads to keep task zones off buildings.
  static const editor = MapboxStyles.MAPBOX_STREETS;

  /// Calm light base map so coloured markers carry the game.
  static const game = MapboxStyles.LIGHT;
  static const defaultZoom = 16.0;
}
