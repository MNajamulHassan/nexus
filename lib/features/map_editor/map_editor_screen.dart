import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:mapbox_maps_flutter/mapbox_maps_flutter.dart' hide Size;

import '../../app/theme.dart';
import '../../core/constants/env.dart';
import '../../core/location/location_models.dart';
import '../../core/location/location_rationale.dart';
import '../../core/location/location_providers.dart';
import '../../core/maps/map_models.dart';
import '../../core/maps/map_style_service.dart';
import '../../core/maps/polygon_service.dart';
import '../../core/widgets/app_error_state.dart';

class MapEditorScreen extends ConsumerStatefulWidget {
  const MapEditorScreen({super.key, this.initial});

  /// Previously confirmed area, reopened for editing.
  final MapEditorResult? initial;

  @override
  ConsumerState<MapEditorScreen> createState() => _MapEditorScreenState();
}

class _MapEditorScreenState extends ConsumerState<MapEditorScreen> {
  final _viewportController = ViewportController();

  bool _loading = true;
  bool _recentering = false;
  LocationError? _locationError;
  AppLocation? _location;
  String? _status;

  MapEditorMode _mode = MapEditorMode.view;
  final List<GeoPoint> _draftVertices = [];
  MapPolygon? _playable;
  final List<MapPolygon> _restricted = [];
  final List<MapPolygon> _tasks = [];
  String? _selectedRestrictedId;
  int _nextId = 1;

  CircleAnnotationManager? _userMarkerManager;
  CircleAnnotationManager? _vertexManager;
  PolylineAnnotationManager? _lineManager;
  PolygonAnnotationManager? _polygonManager;
  CircleAnnotation? _userMarker;

  @override
  void initState() {
    super.initState();
    final initial = widget.initial;
    if (initial != null) {
      _playable = initial.playable.polygon;
      _restricted.addAll([for (final z in initial.restrictedZones) z.polygon]);
      _tasks.addAll([for (final z in initial.taskZones) z.polygon]);
      // Keep new ids clear of the restored ones.
      for (final p in [_playable!, ..._restricted, ..._tasks]) {
        final n = int.tryParse(p.id.split('-').last) ?? 0;
        if (n >= _nextId) {
          _nextId = n + 1;
        }
      }
    }
    _status = initial == null
        ? 'Tap "Playable", then tap the map to outline where the game is played.'
        : 'Editing your saved area.';
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _loadLocation();
    });
  }

  @override
  void dispose() {
    _viewportController.dispose();
    super.dispose();
  }

  Future<void> _loadLocation({bool recenter = false}) async {
    if (!AppEnv.hasMapboxToken) {
      setState(() {
        _loading = false;
        _recentering = false;
        _locationError = const LocationError(
          kind: LocationErrorKind.unknown,
          message:
              'MAPBOX_ACCESS_TOKEN is missing. Run with '
              '--dart-define-from-file=env/dev.json.',
        );
      });
      return;
    }

    if (_loading && recenter) {
      return;
    }
    if (!recenter) {
      await explainLocationIfNeeded(context, ref.read(locationServiceProvider));
      if (!mounted) {
        return;
      }
    }

    setState(() {
      if (recenter) {
        _recentering = true;
      } else {
        _loading = true;
        _locationError = null;
      }
    });

    final result = await ref.read(locationServiceProvider).getCurrentLocation();
    if (!mounted) {
      return;
    }

    switch (result) {
      case LocationFix(:final location):
        setState(() {
          _loading = false;
          _recentering = false;
          _locationError = null;
          _location = location;
        });
        await _showUserMarker(location);
        _moveCamera(location, animate: recenter);
      case LocationError():
        setState(() {
          _loading = false;
          _recentering = false;
          _locationError = result;
        });
    }
  }

  void _moveCamera(AppLocation location, {required bool animate}) {
    _viewportController.moveTo(
      CameraViewportState(
        center: PolygonService.toPoint(
          GeoPoint(longitude: location.longitude, latitude: location.latitude),
        ),
        zoom: MapStyleService.defaultZoom,
      ),
      transition: animate
          ? const FlyViewportTransition(duration: Duration(milliseconds: 800))
          : const ImmediateViewportTransition(),
    );
  }

  Future<void> _onMapCreated(MapboxMap map) async {
    map.addInteraction(TapInteraction.onMap(_onMapTapped));

    _polygonManager = await map.annotations.createPolygonAnnotationManager();
    _lineManager = await map.annotations.createPolylineAnnotationManager();
    _vertexManager = await map.annotations.createCircleAnnotationManager();
    _userMarkerManager = await map.annotations.createCircleAnnotationManager();

    final location = _location;
    if (location != null) {
      await _showUserMarker(location);
    }
    await _redrawAnnotations();
  }

  void _onMapTapped(MapContentGestureContext context) {
    final coordinates = context.point.coordinates;
    final point = GeoPoint(
      longitude: coordinates.lng.toDouble(),
      latitude: coordinates.lat.toDouble(),
    );

    if (_mode == MapEditorMode.view) {
      // Tap a restricted or task zone to select it (last drawn wins on
      // overlap); tap elsewhere to clear the selection.
      final hit = [..._restricted, ..._tasks].reversed
          .where((z) => PolygonService.containsPoint(z.vertices, point))
          .firstOrNull;
      if (hit != null) {
        _selectRestricted(hit.id);
        return;
      }
      if (_selectedRestrictedId != null) {
        setState(() => _selectedRestrictedId = null);
        _redrawAnnotations();
      }
      return;
    }

    setState(() {
      _draftVertices.add(point);
      _status =
          '${_modeLabel(_mode)} · ${_draftVertices.length} point'
          '${_draftVertices.length == 1 ? '' : 's'}';
    });
    _redrawAnnotations();
  }

  Future<void> _showUserMarker(AppLocation location) async {
    final manager = _userMarkerManager;
    if (manager == null) {
      return;
    }

    final geometry = PolygonService.toPoint(
      GeoPoint(longitude: location.longitude, latitude: location.latitude),
    );
    if (_userMarker == null) {
      _userMarker = await manager.create(
        CircleAnnotationOptions(
          geometry: geometry,
          circleColor: NexusTheme.accent.toARGB32(),
          circleRadius: 7,
          circleStrokeColor: NexusTheme.onAccent.toARGB32(),
          circleStrokeWidth: 2,
        ),
      );
      return;
    }

    _userMarker!.geometry = geometry;
    await manager.update(_userMarker!);
  }

  bool _redrawRunning = false;
  bool _redrawAgain = false;

  /// Serialized: a redraw requested mid-flight runs once after the current
  /// one, so two passes never interleave and duplicate annotations.
  Future<void> _redrawAnnotations() async {
    if (_redrawRunning) {
      _redrawAgain = true;
      return;
    }
    _redrawRunning = true;
    try {
      do {
        _redrawAgain = false;
        await _drawAnnotationsOnce();
      } while (_redrawAgain && mounted);
    } finally {
      _redrawRunning = false;
    }
  }

  Future<void> _drawAnnotationsOnce() async {
    final polygons = _polygonManager;
    final lines = _lineManager;
    final vertices = _vertexManager;
    if (polygons == null || lines == null || vertices == null) {
      return;
    }

    await polygons.deleteAll();
    await lines.deleteAll();
    await vertices.deleteAll();
    if (!mounted) {
      return;
    }

    final playable = _playable;
    if (playable != null) {
      final geometry = PolygonService.toPolygon(playable.vertices);
      if (geometry != null) {
        await polygons.create(
          PolygonAnnotationOptions(
            geometry: geometry,
            fillColor: NexusTheme.accent.toARGB32(),
            fillOpacity: 0.28,
            fillOutlineColor: NexusTheme.accent.toARGB32(),
          ),
        );
      }
    }

    for (final zone in _restricted) {
      final geometry = PolygonService.toPolygon(zone.vertices);
      if (geometry == null) {
        continue;
      }
      final selected = zone.id == _selectedRestrictedId;
      await polygons.create(
        PolygonAnnotationOptions(
          geometry: geometry,
          fillColor: NexusTheme.restricted.toARGB32(),
          fillOpacity: selected ? 0.5 : 0.32,
          fillOutlineColor: NexusTheme.restricted.toARGB32(),
        ),
      );
    }

    for (final zone in _tasks) {
      final geometry = PolygonService.toPolygon(zone.vertices);
      if (geometry == null) {
        continue;
      }
      final selected = zone.id == _selectedRestrictedId;
      await polygons.create(
        PolygonAnnotationOptions(
          geometry: geometry,
          fillColor: NexusTheme.task.toARGB32(),
          fillOpacity: selected ? 0.6 : 0.4,
          fillOutlineColor: NexusTheme.textPrimary.toARGB32(),
        ),
      );
    }

    if (_draftVertices.length >= 2) {
      final line = PolygonService.toLineString(_draftVertices);
      if (line != null) {
        await lines.create(
          PolylineAnnotationOptions(
            geometry: line,
            lineColor: _draftColor.toARGB32(),
            lineWidth: 3,
          ),
        );
      }
    }

    for (final vertex in _draftVertices) {
      await vertices.create(
        CircleAnnotationOptions(
          geometry: PolygonService.toPoint(vertex),
          circleColor: _draftColor.toARGB32(),
          circleRadius: 6,
          circleStrokeColor: Colors.white.toARGB32(),
          circleStrokeWidth: 2,
        ),
      );
    }
  }

  Color get _draftColor {
    return switch (_mode) {
      MapEditorMode.drawRestrictedArea => NexusTheme.restricted,
      MapEditorMode.drawTaskArea => NexusTheme.task,
      _ => NexusTheme.accent,
    };
  }

  void _startPlayable() {
    if (_playable != null) {
      setState(() {
        _status = 'Clear the playable area before drawing a new one.';
      });
      return;
    }
    setState(() {
      _mode = MapEditorMode.drawPlayableArea;
      _draftVertices.clear();
      _selectedRestrictedId = null;
      _status = 'Tap the map to add playable-area points.';
    });
    _redrawAnnotations();
  }

  void _startRestricted() {
    setState(() {
      _mode = MapEditorMode.drawRestrictedArea;
      _draftVertices.clear();
      _selectedRestrictedId = null;
      _status = 'Tap the map to add restricted-zone points.';
    });
    _redrawAnnotations();
  }

  void _startTask() {
    setState(() {
      _mode = MapEditorMode.drawTaskArea;
      _draftVertices.clear();
      _selectedRestrictedId = null;
      _status =
          'Tap the map to outline a task zone. Hiders must stand in it for '
          '20 seconds to finish the task.';
    });
    _redrawAnnotations();
  }

  void _completeDraft() {
    if (!PolygonService.canComplete(_draftVertices)) {
      setState(() {
        _status = 'Need at least ${PolygonService.minVertices} points.';
      });
      return;
    }

    final polygon = MapPolygon(
      id: _newId(switch (_mode) {
        MapEditorMode.drawRestrictedArea => 'restricted',
        MapEditorMode.drawTaskArea => 'task',
        _ => 'playable',
      }),
      vertices: List<GeoPoint>.from(_draftVertices),
    );

    setState(() {
      if (_mode == MapEditorMode.drawRestrictedArea) {
        _restricted.add(polygon);
        _status = 'Restricted zone added. ${_restricted.length} total.';
      } else if (_mode == MapEditorMode.drawTaskArea) {
        _tasks.add(polygon);
        _status = 'Task zone added. ${_tasks.length} total.';
      } else {
        _playable = polygon;
        _status = 'Playable area completed.';
      }
      _draftVertices.clear();
      _mode = MapEditorMode.view;
    });
    _redrawAnnotations();
  }

  void _undoLastPoint() {
    if (_draftVertices.isEmpty) {
      return;
    }
    setState(() {
      _draftVertices.removeLast();
      _status = _draftVertices.isEmpty
          ? 'No points left. Tap to add one.'
          : '${_modeLabel(_mode)} · ${_draftVertices.length} point'
                '${_draftVertices.length == 1 ? '' : 's'}';
    });
    _redrawAnnotations();
  }

  void _cancelDrawing() {
    setState(() {
      _draftVertices.clear();
      _mode = MapEditorMode.view;
      _status = 'Drawing cancelled.';
    });
    _redrawAnnotations();
  }

  Future<void> _clearPlayable() async {
    final clear = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Clear the play area?'),
        content: const Text('Restricted zones are kept.'),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: const Text('Keep'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(context).pop(true),
            child: const Text('Clear'),
          ),
        ],
      ),
    );
    if (clear != true || !mounted) {
      return;
    }
    setState(() {
      _playable = null;
      if (_mode == MapEditorMode.drawPlayableArea) {
        _draftVertices.clear();
        _mode = MapEditorMode.view;
      }
      _status = 'Playable area cleared.';
    });
    _redrawAnnotations();
  }

  void _deleteSelectedRestricted() {
    final id = _selectedRestrictedId;
    if (id == null) {
      // Never guess which zone: the button is disabled without a selection.
      return;
    }

    setState(() {
      _restricted.removeWhere((zone) => zone.id == id);
      _tasks.removeWhere((zone) => zone.id == id);
      _selectedRestrictedId = null;
      _status = 'Zone deleted.';
    });
    _redrawAnnotations();
  }

  void _selectRestricted(String id) {
    setState(() {
      _selectedRestrictedId = id;
      _mode = MapEditorMode.view;
      _status = 'Zone selected.';
    });
    _redrawAnnotations();
  }

  Future<void> _confirmArea() async {
    final error = PolygonService.validateForConfirm(
      playable: _playable,
      restrictedZones: _restricted,
      taskZones: _tasks,
    );
    if (error != null) {
      setState(() {
        _status = error;
      });
      return;
    }

    final playable = _playable!;
    final result = MapEditorResult(
      playable: GameZone(
        id: playable.id,
        type: ZoneType.playable,
        polygon: playable,
        name: 'Playable area',
      ),
      restrictedZones: [
        for (var i = 0; i < _restricted.length; i++)
          GameZone(
            id: _restricted[i].id,
            type: ZoneType.restricted,
            polygon: _restricted[i],
            name: 'Restricted ${i + 1}',
          ),
      ],
      taskZones: [
        for (var i = 0; i < _tasks.length; i++)
          GameZone(
            id: _tasks[i].id,
            type: ZoneType.task,
            polygon: _tasks[i],
            name: 'Task ${i + 1}',
          ),
      ],
    );

    if (!mounted) {
      return;
    }

    if (mounted) {
      context.pop(result);
    }
  }

  String _newId(String prefix) => '$prefix-${_nextId++}';

  String _modeLabel(MapEditorMode mode) {
    return switch (mode) {
      MapEditorMode.view => 'View',
      MapEditorMode.drawPlayableArea => 'Draw playable area',
      MapEditorMode.drawRestrictedArea => 'Draw restricted area',
      MapEditorMode.drawTaskArea => 'Draw task zone',
    };
  }

  bool get _isDrawing => _mode != MapEditorMode.view;

  bool get _canConfirm =>
      _playable != null &&
      PolygonService.canComplete(_playable!.vertices) &&
      !_isDrawing;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('Map Editor'),
        actions: [
          Padding(
            padding: const EdgeInsets.only(right: 12),
            child: Center(
              child: Text(
                _modeLabel(_mode),
                style: Theme.of(context).textTheme.labelMedium,
              ),
            ),
          ),
        ],
      ),
      body: _buildBody(),
    );
  }

  Widget _buildBody() {
    if (_loading && _location == null) {
      return const Center(child: CircularProgressIndicator());
    }

    final error = _locationError;
    if (error != null && _location == null) {
      final actionLabel = switch (error.kind) {
        LocationErrorKind.servicesDisabled => 'Open Location Settings',
        LocationErrorKind.permissionDeniedForever => 'Open App Settings',
        _ => null,
      };
      final onAction = switch (error.kind) {
        LocationErrorKind.servicesDisabled => () {
          ref.read(locationServiceProvider).openLocationSettings();
        },
        LocationErrorKind.permissionDeniedForever => () {
          ref.read(locationServiceProvider).openAppSettings();
        },
        _ => null,
      };
      return AppErrorState(
        icon: Icons.map_outlined,
        message: error.message,
        onRetry: () => _loadLocation(),
        secondaryAction: actionLabel == null
            ? null
            : OutlinedButton(onPressed: onAction, child: Text(actionLabel)),
      );
    }

    final location = _location;
    if (location == null) {
      return const Center(child: Text('No location yet.'));
    }

    return Column(
      children: [
        Expanded(
          child: Stack(
            children: [
              MapWidget(
                key: const ValueKey('map-editor-map'),
                styleUri: MapStyleService.satelliteStreets,
                viewport: CameraViewportState(
                  center: PolygonService.toPoint(
                    GeoPoint(
                      longitude: location.longitude,
                      latitude: location.latitude,
                    ),
                  ),
                  zoom: MapStyleService.defaultZoom,
                ),
                viewportController: _viewportController,
                onMapCreated: _onMapCreated,
              ),
              Positioned(
                right: 16,
                bottom: 16,
                child: FloatingActionButton.small(
                  onPressed: _recentering
                      ? null
                      : () => _loadLocation(recenter: true),
                  tooltip: 'Recenter',
                  child: _recentering
                      ? const SizedBox(
                          width: 18,
                          height: 18,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : const Icon(Icons.my_location),
                ),
              ),
            ],
          ),
        ),
        _EditorControls(
          status: _status,
          isDrawing: _isDrawing,
          canComplete: PolygonService.canComplete(_draftVertices),
          canUndo: _draftVertices.isNotEmpty,
          hasPlayable: _playable != null,
          hasRestricted: _restricted.isNotEmpty,
          canConfirm: _canConfirm,
          restricted: _restricted,
          tasks: _tasks,
          selectedRestrictedId: _selectedRestrictedId,
          onDrawPlayable: _startPlayable,
          onAddRestricted: _startRestricted,
          onAddTask: _startTask,
          onComplete: _completeDraft,
          onUndo: _undoLastPoint,
          onCancel: _cancelDrawing,
          onClearPlayable: _clearPlayable,
          onDeleteRestricted: _deleteSelectedRestricted,
          onSelectRestricted: _selectRestricted,
          onConfirm: _confirmArea,
        ),
      ],
    );
  }
}

/// Exposes the compact controls panel for widget tests without needing the
/// real map/location dependencies _MapEditorScreenState pulls in.
@visibleForTesting
Widget buildEditorControlsForTest({String? status}) {
  return _EditorControls(
    status: status,
    isDrawing: false,
    canComplete: false,
    canUndo: true,
    hasPlayable: true,
    hasRestricted: true,
    canConfirm: true,
    restricted: const [
      MapPolygon(
        id: 'zone-1',
        vertices: [
          GeoPoint(longitude: 0, latitude: 0),
          GeoPoint(longitude: 0, latitude: 1),
          GeoPoint(longitude: 1, latitude: 0),
        ],
      ),
    ],
    selectedRestrictedId: null,
    onDrawPlayable: () {},
    onAddRestricted: () {},
    onAddTask: () {},
    onComplete: () {},
    onUndo: () {},
    onCancel: () {},
    onClearPlayable: () {},
    onDeleteRestricted: () {},
    onSelectRestricted: (_) {},
    onConfirm: () {},
  );
}

class _EditorControls extends StatelessWidget {
  const _EditorControls({
    required this.status,
    required this.isDrawing,
    required this.canComplete,
    required this.canUndo,
    required this.hasPlayable,
    required this.hasRestricted,
    required this.canConfirm,
    required this.restricted,
    this.tasks = const [],
    required this.selectedRestrictedId,
    required this.onDrawPlayable,
    required this.onAddRestricted,
    required this.onAddTask,
    required this.onComplete,
    required this.onUndo,
    required this.onCancel,
    required this.onClearPlayable,
    required this.onDeleteRestricted,
    required this.onSelectRestricted,
    required this.onConfirm,
  });

  final String? status;
  final bool isDrawing;
  final bool canComplete;
  final bool canUndo;
  final bool hasPlayable;
  final bool hasRestricted;
  final bool canConfirm;
  final List<MapPolygon> restricted;
  final List<MapPolygon> tasks;
  final String? selectedRestrictedId;
  final VoidCallback onDrawPlayable;
  final VoidCallback onAddRestricted;
  final VoidCallback onAddTask;
  final VoidCallback onComplete;
  final VoidCallback onUndo;
  final VoidCallback onCancel;
  final VoidCallback onClearPlayable;
  final VoidCallback onDeleteRestricted;
  final ValueChanged<String> onSelectRestricted;
  final VoidCallback onConfirm;

  @override
  Widget build(BuildContext context) {
    // Compact icon+short-label actions instead of full-width labelled
    // buttons — those used to wrap across 5-6 rows at 360dp wide, pushing
    // the controls panel to ~70% of the screen and leaving almost nothing
    // for the map. Capped height keeps that from happening again even if
    // more actions are added later.
    return ConstrainedBox(
      constraints: BoxConstraints(
        maxHeight: MediaQuery.sizeOf(context).height * 0.3,
      ),
      child: Material(
        color: NexusTheme.surface,
        child: SafeArea(
          top: false,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(12, 8, 12, 12),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (status != null) ...[
                  Row(
                    children: [
                      const Icon(
                        Icons.info_outline,
                        size: 14,
                        color: NexusTheme.accent,
                      ),
                      const SizedBox(width: 6),
                      Expanded(
                        child: Text(
                          status!,
                          maxLines: 3,
                          overflow: TextOverflow.ellipsis,
                          style: Theme.of(context).textTheme.bodySmall,
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 8),
                ],
                SizedBox(
                  height: 40,
                  child: ListView(
                    scrollDirection: Axis.horizontal,
                    children: [
                      _CompactAction(
                        icon: Icons.crop_square,
                        label: 'Playable',
                        onPressed: isDrawing ? null : onDrawPlayable,
                      ),
                      _CompactAction(
                        icon: Icons.block,
                        iconColor: NexusTheme.restricted,
                        label: 'Restricted',
                        onPressed: isDrawing ? null : onAddRestricted,
                      ),
                      _CompactAction(
                        icon: Icons.flag_outlined,
                        iconColor: NexusTheme.warning,
                        label: 'Task',
                        onPressed: isDrawing ? null : onAddTask,
                      ),
                      _CompactAction(
                        icon: Icons.check,
                        label: 'Complete',
                        onPressed: isDrawing && canComplete ? onComplete : null,
                      ),
                      _CompactAction(
                        icon: Icons.undo,
                        label: 'Undo',
                        onPressed: canUndo ? onUndo : null,
                      ),
                      _CompactAction(
                        icon: Icons.close,
                        label: 'Cancel',
                        onPressed: isDrawing ? onCancel : null,
                      ),
                      _CompactAction(
                        icon: Icons.delete_outline,
                        label: 'Clear',
                        onPressed: hasPlayable ? onClearPlayable : null,
                      ),
                      _CompactAction(
                        icon: Icons.delete_outline,
                        iconColor: NexusTheme.restricted,
                        label: 'Delete zone',
                        onPressed: selectedRestrictedId != null
                            ? onDeleteRestricted
                            : null,
                      ),
                      for (var i = 0; i < restricted.length; i++)
                        Padding(
                          padding: const EdgeInsets.only(right: 8),
                          child: ChoiceChip(
                            label: Text('Zone ${i + 1}'),
                            selected: restricted[i].id == selectedRestrictedId,
                            onSelected: (_) =>
                                onSelectRestricted(restricted[i].id),
                          ),
                        ),
                      for (var i = 0; i < tasks.length; i++)
                        Padding(
                          padding: const EdgeInsets.only(right: 8),
                          child: ChoiceChip(
                            label: Text('Task ${i + 1}'),
                            selected: tasks[i].id == selectedRestrictedId,
                            onSelected: (_) => onSelectRestricted(tasks[i].id),
                          ),
                        ),
                    ],
                  ),
                ),
                const SizedBox(height: 8),
                FilledButton.icon(
                  onPressed: canConfirm ? onConfirm : null,
                  icon: const Icon(Icons.check_circle_outline, size: 18),
                  label: const Text('Confirm Area'),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// One compact icon+short-label action in the horizontally scrolling row.
class _CompactAction extends StatelessWidget {
  const _CompactAction({
    required this.icon,
    required this.label,
    required this.onPressed,
    this.iconColor,
  });

  final IconData icon;
  final String label;
  final VoidCallback? onPressed;
  final Color? iconColor;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(right: 8),
      child: OutlinedButton.icon(
        style: OutlinedButton.styleFrom(
          minimumSize: const Size(0, 40),
          padding: const EdgeInsets.symmetric(horizontal: 10),
          textStyle: const TextStyle(
            fontFamily: NexusTheme.fontDisplay,
            fontSize: 13,
            fontWeight: FontWeight.w800,
          ),
        ),
        onPressed: onPressed,
        icon: Icon(icon, size: 16, color: iconColor),
        label: Text(label),
      ),
    );
  }
}
