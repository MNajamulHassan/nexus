import 'dart:async';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:mapbox_maps_flutter/mapbox_maps_flutter.dart' hide Size;
import 'package:wakelock_plus/wakelock_plus.dart';

import '../../app/debug_config.dart';
import '../../app/theme.dart';
import '../../core/audio/sound_service.dart';
import '../../core/auth/auth_models.dart';
import '../../core/auth/identity_providers.dart';
import '../../core/constants/env.dart';
import '../../core/game/game_providers.dart';
import '../../core/game/lobby_realtime.dart';
import '../../core/location/location_models.dart';
import '../../core/location/location_rationale.dart';
import '../../core/location/location_providers.dart';
import '../../core/maps/map_models.dart';
import '../../core/maps/map_style_service.dart';
import '../../core/maps/polygon_service.dart';
import '../../core/widgets/app_card.dart';
import '../../core/widgets/app_error_state.dart';
import '../../core/widgets/radar_loader.dart';
import '../../models/game.dart';
import '../../models/game_config.dart';
import '../tasks/task_minigames.dart';
import 'last_pings.dart';
import 'task_zones.dart';

class MatchScreen extends ConsumerStatefulWidget {
  const MatchScreen({super.key, required this.gameId});

  final String gameId;

  @override
  ConsumerState<MatchScreen> createState() => _MatchScreenState();
}

class _MatchScreenState extends ConsumerState<MatchScreen> {
  final _viewportController = ViewportController();

  String? _userId;
  bool _loading = true;
  String? _error;
  String? _locationNotice;
  LocationErrorKind? _locationErrorKind;
  Timer? _locationRetryTimer;
  Duration _clockOffset = Duration.zero;

  /// Device time corrected to the server clock (started_at etc. are server
  /// timestamps).
  DateTime get _serverNow => DateTime.now().add(_clockOffset);

  /// Match clock: frozen at the pause moment while the host has paused.
  DateTime get _matchNow => _game?.pausedAt ?? _serverNow;

  /// Inputs each map layer was last drawn from; a tick that changes nothing
  /// skips the delete-and-recreate (and its flicker).
  final Map<String, String> _drawnFrom = {};

  /// True when [layer]'s inputs differ from its last draw.
  bool _layerChanged(String layer, Object inputs) {
    final key = inputs.toString();
    if (_drawnFrom[layer] == key) {
      return false;
    }
    _drawnFrom[layer] = key;
    return true;
  }

  String? _boundsNotice;
  bool _pausing = false;
  String? _visibilityNotice;

  GameRecord? _game;
  List<GamePlayerRecord> _players = const [];
  List<GameZone> _zones = const [];
  List<HiderSighting> _sightings = const [];

  /// Each hider's last reveal position, kept after the reveal closes.
  Map<String, LastPing> _lastPings = const {};
  final Map<String, SeekerSighting> _seekerSightings = {};
  // Other hiders still in play, shown to a hider as dots.
  Map<String, GeoPoint> _teammates = const {};
  List<CatchCandidate> _catchCandidates = const [];

  /// TASK_COMPLETED events already seen. Null until the first fetch seeds
  /// it, so tasks finished before this screen opened stay quiet.
  Set<String>? _seenTaskEvents;

  /// Task zones the team has finished; they vanish from the map.
  Set<String> _doneTasks = const {};
  bool _redTaskDone = false;

  /// The role the zones were last loaded for: green zones are for hiders
  /// only, so an infected hider turned seeker loads them again.
  String? _zonesRole;
  String? _taskRunningZoneId;
  DateTime? _taskDoneAt;
  bool _taskBusy = false;
  bool _wasRevealActive = false;
  Map<String, PlayerProfile> _profiles = const {};
  AppLocation? _myLocation;
  Point? _initialCenter;

  Timer? _syncTimer;
  Timer? _displayTicker;
  Timer? _introTimer;
  Timer? _catchBannerTimer;
  Timer? _heartbeatTimer;
  StreamSubscription<LocationResult>? _locationSub;
  bool _navigatedAway = false;
  bool _tickInFlight = false;
  bool _endingMatch = false;

  /// A heartbeat never re-sends a fix older than this. Past it the GPS has
  /// genuinely gone quiet, and the server must see the player as stale
  /// rather than at a frozen "fresh-looking" position.
  static const _maxHeartbeatFixAge = Duration(seconds: 20);
  bool _showIntro = true;
  bool _showLegend = true;
  String? _catchBanner;

  /// Set while the seeker is holding Catch on this hider.
  ({String seekerId, DateTime since})? _beingCaught;
  Timer? _beingCaughtTimer;
  LobbyRealtimeSubscription? _catchAlerts;

  DateTime? _lastRealFixSentAt;
  DateTime? _lastReportOkAt;
  String? _lastReportError;
  final Map<String, DateTime> _seekerSightingLastSeenAt = {};

  GeoPoint? _selfLastDrawnPosition;
  final Map<String, GeoPoint> _seekerLastDrawnPositions = {};
  final Map<String, GeoPoint> _hiderLastDrawnPositions = {};

  static const _navIconId = 'manhunt-nav-triangle';

  MapboxMap? _mapboxMap;
  PolygonAnnotationManager? _polygonManager;
  PolylineAnnotationManager? _boundaryLineManager;
  CircleAnnotationManager? _boundaryNodeManager;
  PolylineAnnotationManager? _catchRadiusManager;

  /// Where the seeker's catch radius sits on screen, for the radar sweep.
  final _radar = ValueNotifier<({Offset center, double radius})?>(null);
  PolylineAnnotationManager? _pingRingManager;
  CircleAnnotationManager? _selfMarkerManager;
  PointAnnotationManager? _selfIconManager;
  CircleAnnotationManager? _hiderMarkerManager;
  CircleAnnotationManager? _seekerMarkerManager;
  PointAnnotationManager? _seekerIconManager;

  @override
  void initState() {
    super.initState();
    _userId = ref.read(playerIdentityProvider).value?.userId;
    WidgetsBinding.instance.addPostFrameCallback((_) => _bootstrap());
  }

  @override
  void dispose() {
    _stopTimers();
    _viewportController.dispose();
    _radar.dispose();
    _beingCaughtTimer?.cancel();
    unawaited(_catchAlerts?.dispose());
    unawaited(_disableWakelock());
    super.dispose();
  }

  void _stopTimers() {
    _syncTimer?.cancel();
    _syncTimer = null;
    _displayTicker?.cancel();
    _displayTicker = null;
    _introTimer?.cancel();
    _introTimer = null;
    _catchBannerTimer?.cancel();
    _catchBannerTimer = null;
    _heartbeatTimer?.cancel();
    _heartbeatTimer = null;
    _locationRetryTimer?.cancel();
    unawaited(_locationSub?.cancel());
    _locationSub = null;
  }

  Future<void> _disableWakelock() async {
    try {
      await WakelockPlus.disable();
    } catch (_) {
      // Best-effort; nothing to surface if the platform call fails.
    }
  }

  Future<void> _bootstrap() async {
    if (!AppEnv.hasMapboxToken) {
      setState(() {
        _loading = false;
        _error =
            'MAPBOX_ACCESS_TOKEN is missing. Run with '
            '--dart-define-from-file=env/dev.json.';
      });
      return;
    }
    try {
      await WakelockPlus.enable();
    } catch (_) {
      // Best-effort; the match still works if the screen can sleep.
    }
    try {
      final repo = ref.read(gameRepositoryProvider);
      _catchAlerts = repo.subscribeCatchAlerts(
        gameId: widget.gameId,
        onAlert: _onCatchAlert,
      );
      unawaited(
        repo.fetchClockOffset().then((offset) {
          if (offset != null) {
            _clockOffset = offset;
          }
        }),
      );
      final game = await repo.fetchGame(widget.gameId);
      final players = await repo.fetchPlayers(widget.gameId);
      final zones = await repo.fetchZones(widget.gameId);
      final profiles = await repo.fetchProfiles([
        for (final player in players) player.playerId,
      ]);
      if (!mounted) {
        return;
      }

      setState(() {
        _game = game;
        _players = players;
        _zones = zones;
        _profiles = profiles;
        _loading = false;
      });

      if (game.status == 'FINISHED' || game.status == 'CLOSED') {
        _goToResults();
        return;
      }
      final startedAt = game.startedAt;
      // Only when the match just began, not on every reopen during hiding.
      if (game.status == 'HIDING_PHASE' &&
          startedAt != null &&
          _serverNow.difference(startedAt).inSeconds < 15) {
        SoundService.instance.play(Sfx.matchStart);
      }

      await explainLocationIfNeeded(context, ref.read(locationServiceProvider));
      if (!mounted) {
        return;
      }
      _startLocationStream();
      _displayTicker = Timer.periodic(const Duration(seconds: 1), (_) {
        if (mounted) {
          setState(() {});
          _checkTaskHold();
          _checkRevealStart();
        }
      });
      _syncTimer = Timer.periodic(const Duration(seconds: 3), (_) => _tick());
      _heartbeatTimer = Timer.periodic(
        const Duration(seconds: 5),
        (_) => unawaited(_sendHeartbeat()),
      );
      unawaited(_tick());
      _introTimer = Timer(const Duration(milliseconds: 1100), () {
        if (mounted) {
          setState(() => _showIntro = false);
        }
      });
    } catch (error) {
      if (!mounted) {
        return;
      }
      setState(() {
        _loading = false;
        _error = _friendlyError(error);
      });
    }
  }

  Future<void> _tick() async {
    // Timer.periodic does not wait for the previous async tick. On a slow
    // network overlapping ticks would apply responses out of order (an old
    // snapshot overwriting a newer one), so only one tick runs at a time.
    if (!mounted || _navigatedAway || _tickInFlight) {
      return;
    }
    _tickInFlight = true;
    try {
      await _tickBody();
    } finally {
      _tickInFlight = false;
    }
  }

  Future<void> _tickBody() async {
    final repo = ref.read(gameRepositoryProvider);
    GameRecord game;
    List<GamePlayerRecord> players;
    try {
      // Core state: this must always land, even if the optional visibility
      // fetches below fail — otherwise a single bad RPC call permanently
      // freezes the phase/role display.
      game = await repo.syncMatchState(widget.gameId);
      players = await repo.fetchPlayers(widget.gameId);
    } catch (_) {
      return; // Transient network hiccup; the next tick retries.
    }

    if (!mounted) {
      return;
    }
    final previouslyEliminated = _players
        .where((p) => p.isEliminated)
        .map((p) => p.playerId)
        .toSet();
    final previouslyHiderIds = _players
        .where((p) => p.isHider)
        .map((p) => p.playerId)
        .toSet();
    if (_game?.status == 'HIDING_PHASE' && game.status == 'ACTIVE') {
      SoundService.instance.play(Sfx.huntStart);
    }
    setState(() {
      _game = game;
      _players = players;
    });
    final newlyEliminated = players
        .where(
          (p) => p.isEliminated && !previouslyEliminated.contains(p.playerId),
        )
        .toList();
    if (newlyEliminated.isNotEmpty) {
      final name =
          _profiles[newlyEliminated.first.playerId]?.displayName ?? 'A hider';
      _showCatchBanner('$name was caught!');
      _playCatchSound(players, newlyEliminated);
    }

    if (game.mode == GameMode.infected) {
      final newlyInfected = players
          .where((p) => p.isSeeker && previouslyHiderIds.contains(p.playerId))
          .toList();
      if (newlyInfected.isNotEmpty) {
        _playCatchSound(players, newlyInfected);
        final myId = _userId;
        if (myId != null && newlyInfected.any((p) => p.playerId == myId)) {
          _showCatchBanner('You were infected - you are now a seeker');
        } else {
          final name =
              _profiles[newlyInfected.first.playerId]?.displayName ?? 'A hider';
          _showCatchBanner('$name was infected');
        }
      }
    }

    if (game.status == 'FINISHED' || game.status == 'CLOSED') {
      _goToResults();
      return;
    }

    final userId = _userId;
    final mine = userId == null ? null : _lookup(players, userId);
    // Started now so it runs alongside the role-specific fetches below.
    final teammatesFuture =
        mine?.isHider == true &&
            (game.status == 'HIDING_PHASE' || game.status == 'ACTIVE')
        ? repo
              .fetchHiderTeammates(widget.gameId)
              .then<Map<String, GeoPoint>?>((v) => v, onError: (_) => null)
        : null;
    if (mine?.isSeeker != true) {
      _lastPings = const {};
    }
    if (mine?.isHider != true) {
      // Stale leftovers from a hider stint that ended (role flipped to
      // SEEKER, or the match ended) — nothing keeps these fresh once we
      // stop polling fetchSeekerLocation, so drop them instead of letting
      // _redrawSeekerMarkers keep drawing a frozen last-known position.
      _seekerSightings.clear();
      _seekerSightingLastSeenAt.clear();
    }
    try {
      if (mine?.isSeeker == true && game.status == 'ACTIVE') {
        final (sightings, candidates) = await (
          repo.fetchSeekerView(widget.gameId),
          repo.fetchCatchCandidates(widget.gameId),
        ).wait;
        if (!mounted) {
          return;
        }
        setState(() {
          _sightings = sightings;
          _lastPings = updateLastPings(
            _lastPings,
            sightings,
            _serverNow,
            {
              for (final p in _players)
                if (p.isHider && p.status == 'ACTIVE') p.playerId,
            },
            // A full cycle: by then a newer reveal has replaced it.
            Duration(seconds: game.revealIntervalSeconds),
          );
          _catchCandidates = candidates;
          _visibilityNotice = null;
        });
      } else if (mine?.isHider == true && game.status == 'ACTIVE') {
        final seekerSightings = await repo.fetchSeekerLocation(widget.gameId);
        if (!mounted) {
          return;
        }
        setState(() {
          final now = DateTime.now();
          final seenNow = <String>{};
          for (final sighting in seekerSightings) {
            seenNow.add(sighting.seekerId);
            _seekerSightings[sighting.seekerId] = sighting;
            _seekerSightingLastSeenAt[sighting.seekerId] = now;
          }
          // A seeker's last fix may just be briefly stale (e.g. a
          // stationary device), not actually gone — keep showing them for
          // a grace window instead of vanishing the marker instantly.
          final stale = _seekerSightingLastSeenAt.entries
              .where(
                (entry) =>
                    !seenNow.contains(entry.key) &&
                    now.difference(entry.value) > const Duration(seconds: 45),
              )
              .map((entry) => entry.key)
              .toList();
          for (final id in stale) {
            _seekerSightings.remove(id);
            _seekerSightingLastSeenAt.remove(id);
          }
          _visibilityNotice = null;
        });
      }
    } catch (error) {
      // Keep last-known sightings/candidates; next tick retries. Surface
      // the error instead of swallowing it outright — this is exactly the
      // kind of failure that otherwise looks like "nothing is happening."
      if (mounted) {
        setState(() => _visibilityNotice = _friendlyError(error));
      }
    }
    if (teammatesFuture != null) {
      // Null on failure: keep the last positions; the next tick retries.
      final teammates = await teammatesFuture;
      if (teammates != null && mounted) {
        setState(() => _teammates = teammates);
      }
    } else if (_teammates.isNotEmpty) {
      setState(() => _teammates = const {});
    }
    if (mine != null && mine.role != _zonesRole) {
      _zonesRole = mine.role;
      unawaited(_reloadZones());
    }
    final myLocation = _myLocation;
    if (myLocation != null) {
      // Role (and therefore marker colour / catch-radius visibility) may
      // have just changed above; redraw now instead of waiting for the
      // next real GPS fix or heartbeat.
      unawaited(_showSelfMarker(myLocation));
    }
    unawaited(_redrawHiders());
    unawaited(_redrawSeekerMarkers());
    unawaited(_drawCatchRadius());
    if (game.status == 'ACTIVE' && game.tasksRequired != null) {
      unawaited(_refreshTasks());
    }
  }

  Future<void> _reloadZones() async {
    try {
      final zones = await ref
          .read(gameRepositoryProvider)
          .fetchZones(widget.gameId);
      if (!mounted) {
        return;
      }
      setState(() => _zones = zones);
      await _drawZones();
    } catch (_) {
      // The old zones stay up; the next completion or role change retries.
    }
  }

  Future<void> _refreshTasks() async {
    try {
      final all = await ref
          .read(gameRepositoryProvider)
          .fetchTaskCompletions(widget.gameId);
      if (!mounted) {
        return;
      }
      final seen = _seenTaskEvents;
      final fresh = seen == null
          ? const <TaskCompletion>[]
          : newCompletions(all, seen);
      setState(() {
        _seenTaskEvents = {for (final c in all) c.eventId};
        _doneTasks = {for (final c in all) c.zoneId};
        _redTaskDone = all.any((c) => c.color == 'red');
      });
      if (fresh.isNotEmpty) {
        final last = fresh.last;
        final who = last.playerId == _userId
            ? 'You'
            : _profiles[last.playerId]?.displayName ?? 'A hider';
        final required = _game?.tasksRequired;
        final mine = _myPlayer;
        if (mine?.isSeeker == true && fresh.any((c) => c.color == 'red')) {
          SoundService.instance.play(Sfx.redAlert);
        } else if (mine?.isHider == true && last.playerId != _userId) {
          SoundService.instance.play(Sfx.teammateTask);
        }
        _showCatchBanner(
          '$who finished ${last.zoneName ?? 'a task'}'
          '${required == null ? '' : ' · ${all.length}/$required'}',
        );
        unawaited(_reloadZones());
      }
    } catch (_) {
      // The next tick retries; the alert only arrives a little late.
    }
  }

  String? get _taskProgress {
    final required = _game?.tasksRequired;
    if (required == null) {
      return null;
    }
    final done = _doneTasks.length;
    return 'Tasks $done/$required'
        '${_redTaskDone ? '' : ' · a red one still needed'}';
  }

  /// The unfinished task zone this hider is standing in, if any.
  GameZone? get _openTaskZone {
    final location = _myLocation;
    if (location == null ||
        _myPlayer?.isHider != true ||
        _myPlayer?.status != 'ACTIVE' ||
        _game?.status != 'ACTIVE') {
      return null;
    }
    return openTaskZoneAt(
      _zones,
      GeoPoint(longitude: location.longitude, latitude: location.latitude),
      _doneTasks,
    );
  }

  Future<void> _startTask(GameZone zone) async {
    setState(() => _taskBusy = true);
    try {
      // The server checks its last stored fix; send ours so a hider who just
      // walked in is not told they are outside.
      if (_myLocation case final location?) {
        await _reportLocation(location);
      }
      final hold = await ref
          .read(gameRepositoryProvider)
          .startTask(widget.gameId, zone.id);
      if (!mounted) {
        return;
      }
      SoundService.instance.play(Sfx.taskStart);
      // +1 s so the server's own hold clock has surely run out.
      final doneAt = DateTime.now().add(hold + const Duration(seconds: 1));
      final isMinigame = zone.kind != 'hold';
      setState(() {
        _taskRunningZoneId = zone.id;
        // A minigame finishes when it is solved, not when the clock runs out.
        _taskDoneAt = isMinigame ? null : doneAt;
      });
      if (isMinigame) {
        unawaited(_playMinigame(zone, doneAt));
      }
    } on LobbyException catch (error) {
      _showError(error);
    } finally {
      if (mounted) {
        setState(() => _taskBusy = false);
      }
    }
  }

  /// Set while a minigame is open; firing it closes the minigame.
  ValueNotifier<bool>? _minigameCancel;

  void _resetTask(String banner) {
    _minigameCancel?.value = true;
    setState(() {
      _taskRunningZoneId = null;
      _taskDoneAt = null;
    });
    _showCatchBanner(banner);
  }

  Future<void> _playMinigame(GameZone zone, DateTime doneAt) async {
    final cancel = _minigameCancel = ValueNotifier(false);
    final solved = await showTaskMinigame(context, zone.kind, cancel: cancel);
    if (identical(_minigameCancel, cancel)) {
      _minigameCancel = null;
    }
    cancel.dispose();
    if (!mounted || _taskRunningZoneId != zone.id) {
      return; // Walked out of the zone meanwhile; already reset.
    }
    setState(() {
      if (solved) {
        _taskDoneAt = doneAt;
      } else {
        _taskRunningZoneId = null;
      }
    });
  }

  /// Called every second: finishes a hold that ran its time, or drops one
  /// the hider walked out of.
  void _checkTaskHold() {
    final zoneId = _taskRunningZoneId;
    final doneAt = _taskDoneAt;
    if (zoneId == null || _taskBusy) {
      return;
    }
    if (_game?.isPaused == true) {
      // The server refuses tasks while paused and its hold clock keeps going.
      _resetTask('Match paused - start the task again after');
      return;
    }
    if (_openTaskZone?.id != zoneId) {
      _resetTask('You left the task zone - start again');
      return;
    }
    if (doneAt != null && !DateTime.now().isBefore(doneAt)) {
      unawaited(_completeTask(zoneId));
    }
  }

  /// Pings once as each reveal window opens (hiders exposed).
  void _checkRevealStart() {
    final active = _revealActive && _game?.status == 'ACTIVE';
    if (active && !_wasRevealActive) {
      SoundService.instance.play(Sfx.reveal);
    }
    _wasRevealActive = active;
  }

  /// Bad news for the hider who was caught (and their side), good news for
  /// the seekers.
  void _playCatchSound(
    List<GamePlayerRecord> players,
    List<GamePlayerRecord> caught,
  ) {
    final userId = _userId;
    final mine = userId == null ? null : _lookup(players, userId);
    final iWasCaught = caught.any((p) => p.playerId == userId);
    SoundService.instance.play(
      !iWasCaught && mine?.isSeeker == true ? Sfx.catchMade : Sfx.caught,
    );
  }

  Future<void> _completeTask(String zoneId) async {
    setState(() => _taskBusy = true);
    try {
      await ref
          .read(gameRepositoryProvider)
          .completeTask(widget.gameId, zoneId);
      SoundService.instance.play(Sfx.taskDone);
      if (mounted) {
        setState(() => _doneTasks = {..._doneTasks, zoneId});
      }
    } on LobbyException catch (error) {
      _showError(error);
    } finally {
      if (mounted) {
        setState(() {
          _taskBusy = false;
          _taskRunningZoneId = null;
          _taskDoneAt = null;
        });
      }
    }
    unawaited(_refreshTasks());
  }

  Future<void> _catchHider(String hiderId) async {
    await ref.read(gameRepositoryProvider).attemptCatch(widget.gameId, hiderId);
    unawaited(_tick());
  }

  void _showError(LobbyException error) {
    if (mounted) {
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(error.message)));
    }
  }

  bool get _isHost {
    final userId = _userId;
    return userId != null && _game?.hostId == userId;
  }

  /// Null when the player is inside the play area and outside every
  /// restricted zone.
  String? _outOfBoundsMessage(AppLocation location) {
    final here = GeoPoint(
      longitude: location.longitude,
      latitude: location.latitude,
    );
    for (final zone in _zones) {
      final inside = PolygonService.containsPoint(zone.polygon.vertices, here);
      if (zone.type == ZoneType.playable && !inside) {
        return 'You are outside the play area. Head back inside.';
      }
      if (zone.type == ZoneType.restricted && inside) {
        return 'You are in an out-of-bounds zone. Move out of it.';
      }
    }
    return null;
  }

  Future<void> _togglePause() async {
    final paused = _game?.isPaused == true;
    setState(() => _pausing = true);
    try {
      final game = await ref
          .read(gameRepositoryProvider)
          .setPaused(widget.gameId, paused: !paused);
      if (mounted) {
        setState(() => _game = game);
      }
    } on LobbyException catch (error) {
      _showError(error);
    } finally {
      if (mounted) {
        setState(() => _pausing = false);
      }
    }
  }

  Future<void> _confirmEndMatch() async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('End match?'),
        content: const Text(
          'This ends the match for every player right now and shows results.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: const Text('Keep playing'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(context).pop(true),
            child: const Text('End match'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted || _endingMatch) {
      return;
    }
    setState(() => _endingMatch = true);
    try {
      await ref.read(gameRepositoryProvider).endGame(widget.gameId);
      _goToResults();
    } on LobbyException catch (error) {
      if (!mounted) {
        return;
      }
      setState(() => _endingMatch = false);
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(error.message)));
    }
  }

  void _onCatchAlert(String hiderId, String seekerId, bool holding) {
    if (!mounted || hiderId != _userId || _myPlayer?.isHider != true) {
      return;
    }
    _beingCaughtTimer?.cancel();
    if (!holding) {
      setState(() => _beingCaught = null);
      return;
    }
    if (_beingCaught == null) {
      HapticFeedback.heavyImpact();
      SoundService.instance.play(Sfx.redAlert);
    }
    setState(() => _beingCaught = (seekerId: seekerId, since: DateTime.now()));
    // A lost "stopped" message must not leave the warning up for good.
    _beingCaughtTimer = Timer(const Duration(seconds: 7), () {
      if (mounted) {
        setState(() => _beingCaught = null);
      }
    });
  }

  void _showCatchBanner(String message) {
    _catchBannerTimer?.cancel();
    setState(() => _catchBanner = message);
    _catchBannerTimer = Timer(const Duration(seconds: 3), () {
      if (mounted) {
        setState(() => _catchBanner = null);
      }
    });
  }

  void _goToResults() {
    if (_navigatedAway) {
      return;
    }
    _navigatedAway = true;
    _stopTimers();
    unawaited(_disableWakelock());
    if (mounted) {
      context.go('/results/${widget.gameId}');
    }
  }

  GamePlayerRecord? _lookup(List<GamePlayerRecord> players, String userId) {
    for (final player in players) {
      if (player.playerId == userId) {
        return player;
      }
    }
    return null;
  }

  GamePlayerRecord? get _myPlayer {
    final userId = _userId;
    if (userId == null) {
      return null;
    }
    return _lookup(_players, userId);
  }

  void _restartLocationStream() {
    _locationRetryTimer?.cancel();
    unawaited(_locationSub?.cancel());
    _startLocationStream();
  }

  void _startLocationStream() {
    _locationSub = ref.read(locationServiceProvider).watchPosition().listen((
      result,
    ) {
      if (!mounted) {
        return;
      }
      switch (result) {
        case LocationFix(:final location):
          final point = PolygonService.toPoint(
            GeoPoint(
              longitude: location.longitude,
              latitude: location.latitude,
            ),
          );
          final accuracy = location.accuracyMeters;
          setState(() {
            _myLocation = location;
            // Fixes worse than 100m are dropped server-side; tell the player
            // instead of silently never being tracked.
            _locationNotice = accuracy == null || accuracy > 100
                ? 'GPS signal too weak '
                      '(${accuracy?.toStringAsFixed(0) ?? '?'}m). '
                      'Move to open sky — you are not being tracked.'
                : null;
            _locationErrorKind = null;
            _boundsNotice = _outOfBoundsMessage(location);
            _initialCenter ??= point;
          });
          unawaited(_showSelfMarker(location));
          _lastRealFixSentAt = DateTime.now();
          unawaited(_reportLocation(location));
          unawaited(_drawCatchRadius());
        case LocationError(:final kind, :final message):
          setState(() {
            _locationNotice = message;
            _locationErrorKind = kind;
          });
          // Resubscribe so tracking resumes once GPS/permission is back.
          // Not for a plain denial (it would re-prompt every few seconds;
          // the player retries by hand) or approximate-only (stream lives on).
          if (kind != LocationErrorKind.permissionDenied &&
              kind != LocationErrorKind.approximateOnly) {
            _locationRetryTimer?.cancel();
            _locationRetryTimer = Timer(const Duration(seconds: 5), () {
              if (mounted && !_navigatedAway) {
                _restartLocationStream();
              }
            });
          }
      }
    });
  }

  /// Keeps the server's last-known fix fresh for a device that hasn't
  /// moved enough to trigger a new GPS fix (distanceFilter-gated stream),
  /// so `server_received_at` doesn't go stale just from standing still.
  Future<void> _sendHeartbeat() async {
    if (!mounted || _navigatedAway) {
      return;
    }
    final location = _myLocation;
    if (location == null) {
      return;
    }
    final accuracy = location.accuracyMeters;
    if (accuracy == null || accuracy > 100) {
      return;
    }
    final lastReal = _lastRealFixSentAt;
    if (lastReal != null &&
        DateTime.now().difference(lastReal) < const Duration(seconds: 4)) {
      return;
    }
    if (lastReal == null ||
        DateTime.now().difference(lastReal) > _maxHeartbeatFixAge) {
      // GPS has gone quiet; never pass a stale position off as fresh.
      if (mounted) {
        setState(() => _locationNotice = 'Waiting for a fresh GPS fix…');
      }
      return;
    }
    // client_timestamp is display-only, so refreshing it here keeps the
    // marker-age debug readout meaningful instead of showing a timestamp
    // that's minutes stale while the heartbeat keeps the server row fresh.
    final refreshed = AppLocation(
      latitude: location.latitude,
      longitude: location.longitude,
      timestamp: DateTime.now(),
      precision: location.precision,
      accuracyMeters: location.accuracyMeters,
      altitudeMeters: location.altitudeMeters,
      speedMetersPerSecond: location.speedMetersPerSecond,
      headingDegrees: location.headingDegrees,
    );
    await _reportLocation(refreshed);
  }

  Future<void> _reportLocation(AppLocation location) async {
    final me = _myPlayer;
    final status = _game?.status;
    if (me?.isEliminated == true ||
        (status != 'HIDING_PHASE' && status != 'ACTIVE')) {
      // Eliminated players and finished matches are no longer tracked.
      return;
    }
    try {
      await ref
          .read(gameRepositoryProvider)
          .reportLocation(widget.gameId, location);
      if (mounted) {
        setState(() {
          _lastReportOkAt = DateTime.now();
          _lastReportError = null;
        });
      }
    } catch (error) {
      // Next fix/heartbeat retries; a dropped update is not fatal, but it's
      // no longer swallowed outright — the debug overlay can surface it.
      if (mounted) {
        setState(() => _lastReportError = '$error');
      }
    }
  }

  Future<void> _onMapCreated(MapboxMap map) async {
    _mapboxMap = map;
    // The built-in scale bar/compass overlap the HUD card; this game needs
    // neither.
    await map.scaleBar.updateSettings(ScaleBarSettings(enabled: false));
    await map.compass.updateSettings(CompassSettings(enabled: false));
    // Required attribution — never disable it — just lifted clear of the
    // bottom-left reset-north button instead of sitting underneath it.
    await map.attribution.updateSettings(
      AttributionSettings(marginLeft: 16, marginBottom: 88),
    );
    await map.logo.updateSettings(
      LogoSettings(marginLeft: 16, marginBottom: 88),
    );
    await _registerNavIcon(map);

    _polygonManager = await map.annotations.createPolygonAnnotationManager();
    _boundaryLineManager = await map.annotations
        .createPolylineAnnotationManager();
    _boundaryNodeManager = await map.annotations
        .createCircleAnnotationManager();
    _catchRadiusManager = await map.annotations
        .createPolylineAnnotationManager();
    _pingRingManager = await map.annotations.createPolylineAnnotationManager();
    _selfMarkerManager = await map.annotations.createCircleAnnotationManager();
    _selfIconManager = await map.annotations.createPointAnnotationManager();
    _drawnFrom.clear();
    _hiderMarkerManager = await map.annotations.createCircleAnnotationManager();
    _seekerMarkerManager = await map.annotations
        .createCircleAnnotationManager();
    _seekerIconManager = await map.annotations.createPointAnnotationManager();

    await _drawZones();
    final location = _myLocation;
    if (location != null) {
      await _showSelfMarker(location);
    }
    await _redrawHiders();
    await _redrawSeekerMarkers();
    await _drawCatchRadius();
  }

  /// Renders a simple upward-pointing triangle to a raster image once and
  /// registers it as a tintable (SDF) style icon — reused for both the
  /// "you" marker (rotated to heading) and the seeker marker (rotated 180°
  /// to point down), matching the reference design's arrow/triangle shapes
  /// instead of plain circles.
  Future<void> _registerNavIcon(MapboxMap map) async {
    const size = 64.0;
    final recorder = ui.PictureRecorder();
    final canvas = Canvas(recorder);
    final path = Path()
      ..moveTo(size / 2, 0)
      ..lineTo(size - 6, size - 4)
      ..lineTo(size / 2, size * 0.68)
      ..lineTo(6, size - 4)
      ..close();
    canvas.drawPath(path, Paint()..color = const Color(0xFFFFFFFF));
    final picture = recorder.endRecording();
    final image = await picture.toImage(size.toInt(), size.toInt());
    final styleImage = await StyleImage.fromImage(image);
    await map.addImage(_navIconId, 1.0, styleImage, sdf: true);
  }

  Future<void> _drawZones() async {
    final polygons = _polygonManager;
    final lines = _boundaryLineManager;
    final nodes = _boundaryNodeManager;
    if (polygons == null || lines == null || nodes == null) {
      return;
    }
    await polygons.deleteAll();
    await lines.deleteAll();
    await nodes.deleteAll();

    for (final zone in _zones) {
      final vertices = zone.polygon.vertices;
      final isPlayable = zone.type == ZoneType.playable;
      final color = switch (zone.type) {
        ZoneType.playable => NexusTheme.accent,
        ZoneType.restricted => NexusTheme.restricted,
        ZoneType.task =>
          zone.isRedTask ? NexusTheme.taskRed : NexusTheme.taskGreen,
      };
      final outline = PolygonService.toLineString(
        PolygonService.closedRing(vertices),
      );

      // Restricted zones get a solid fill. The playable area gets only a
      // faint tint (its boundary is the outline below) — a flat full-
      // opacity fill would read as a solid shape rather than a tactical
      // play-area outline.
      final fill = PolygonService.toPolygon(vertices);
      if (fill != null) {
        await polygons.create(
          PolygonAnnotationOptions(
            geometry: fill,
            fillColor: color.toARGB32(),
            fillOpacity: isPlayable
                ? 0.05
                : zone.type == ZoneType.task && _doneTasks.contains(zone.id)
                ? 0.12
                : 0.3,
            fillOutlineColor: color.toARGB32(),
          ),
        );
      }

      if (outline != null) {
        // Glow pass (wide, blurred, translucent) under a crisp line.
        await lines.create(
          PolylineAnnotationOptions(
            geometry: outline,
            lineColor: color.toARGB32(),
            lineWidth: 10,
            lineBlur: 8,
            lineOpacity: 0.45,
          ),
        );
        await lines.create(
          PolylineAnnotationOptions(
            geometry: outline,
            lineColor: color.toARGB32(),
            lineWidth: 2,
          ),
        );
      }

      if (isPlayable) {
        for (final vertex in vertices) {
          await nodes.create(
            CircleAnnotationOptions(
              geometry: PolygonService.toPoint(vertex),
              circleColor: NexusTheme.background.toARGB32(),
              circleRadius: 4,
              circleStrokeColor: color.toARGB32(),
              circleStrokeWidth: 2,
            ),
          );
        }
      }
    }
  }

  /// Glowing marker: a wide blurred halo under a crisp dot. [hollow] draws
  /// the dot as an unfilled ring instead of a solid fill — used to tell
  /// "you" (solid) apart from a hider sighting (hollow) at the same hue.
  Future<void> _createGlowMarker(
    CircleAnnotationManager manager,
    Point geometry,
    Color color, {
    bool hollow = false,
    double opacity = 1,
  }) async {
    await manager.create(
      CircleAnnotationOptions(
        geometry: geometry,
        circleColor: color.toARGB32(),
        circleRadius: 20,
        circleBlur: 1,
        circleOpacity: 0.35 * opacity,
      ),
    );
    await manager.create(
      CircleAnnotationOptions(
        geometry: geometry,
        circleColor: color.toARGB32(),
        circleOpacity: hollow ? 0 : opacity,
        circleRadius: 8,
        circleStrokeColor: hollow
            ? color.toARGB32()
            : NexusTheme.textPrimary.toARGB32(),
        circleStrokeWidth: hollow ? 3 : 2,
        circleStrokeOpacity: opacity,
      ),
    );
  }

  /// Glowing halo + a rotated nav-triangle icon on top — "you" rotates to
  /// GPS travel heading; the seeker marker (below) is always rotated to
  /// point straight down, matching the reference design.
  Future<void> _createNavMarker(
    CircleAnnotationManager glowManager,
    PointAnnotationManager iconManager,
    Point geometry,
    Color color,
    double rotationDegrees,
  ) async {
    await glowManager.create(
      CircleAnnotationOptions(
        geometry: geometry,
        circleColor: color.toARGB32(),
        circleRadius: 22,
        circleBlur: 1,
        circleOpacity: 0.35,
      ),
    );
    await iconManager.create(
      PointAnnotationOptions(
        geometry: geometry,
        iconImage: _navIconId,
        iconColor: color.toARGB32(),
        iconRotate: rotationDegrees,
        iconSize: 1.0,
      ),
    );
  }

  Future<void> _showSelfMarker(AppLocation location) async {
    final glowManager = _selfMarkerManager;
    final iconManager = _selfIconManager;
    if (glowManager == null || iconManager == null) {
      return;
    }
    final point = _stableGeoPoint(
      _selfLastDrawnPosition,
      GeoPoint(longitude: location.longitude, latitude: location.latitude),
      location.accuracyMeters,
    );
    _selfLastDrawnPosition = point;
    await glowManager.deleteAll();
    await iconManager.deleteAll();
    // Your own marker is always sky blue, regardless of role — only other
    // seekers (never you) are drawn as the red threat marker.
    const color = NexusTheme.you;
    await _createNavMarker(
      glowManager,
      iconManager,
      PolygonService.toPoint(point),
      color,
      location.headingDegrees ?? 0,
    );
  }

  /// Suppresses pure GPS jitter: a new fix within min(accuracy, 10)m of the
  /// last position actually drawn is treated as "didn't move," so markers
  /// don't visibly jump around a stationary device's noise.
  GeoPoint _stableGeoPoint(
    GeoPoint? lastDrawn,
    GeoPoint next,
    double? accuracyMeters,
  ) {
    if (lastDrawn == null) {
      return next;
    }
    final threshold = math.min(accuracyMeters ?? 10, 10);
    final moved = _distanceMeters(
      lastDrawn.latitude,
      lastDrawn.longitude,
      next.latitude,
      next.longitude,
    );
    return moved < threshold ? lastDrawn : next;
  }

  /// Simple equirectangular approximation — matches the one already used
  /// by [_geodesicCircle] below. Good enough at match-sized distances.
  double _distanceMeters(double lat1, double lon1, double lat2, double lon2) {
    const metersPerDegreeLat = 111320.0;
    final metersPerDegreeLon = 111320.0 * math.cos(lat1 * math.pi / 180);
    final dLat = (lat2 - lat1) * metersPerDegreeLat;
    final dLon = (lon2 - lon1) * metersPerDegreeLon;
    return math.sqrt(dLat * dLat + dLon * dLon);
  }

  Future<void> _redrawHiders() async {
    final manager = _hiderMarkerManager;
    if (manager == null) {
      return;
    }
    if (!_layerChanged('hiders', [
      for (final p in _lastPings.values)
        '${p.sighting.playerId}${p.sighting.latitude}${p.sighting.longitude}${_sightings.any((s) => s.playerId == p.sighting.playerId)}',
      for (final c in _catchCandidates)
        '${c.hiderId}${c.latitude}${c.longitude}',
      _teammates,
    ])) {
      return;
    }
    await manager.deleteAll();
    await _pingRingManager?.deleteAll();
    final seen = <String>{};
    final stillTracked = <String>{};
    final liveIds = {for (final s in _sightings) s.playerId};
    for (final ping in _lastPings.values) {
      final sighting = ping.sighting;
      final live = liveIds.contains(sighting.playerId);
      seen.add(sighting.playerId);
      stillTracked.add(sighting.playerId);
      final point = _stableGeoPoint(
        _hiderLastDrawnPositions[sighting.playerId],
        GeoPoint(longitude: sighting.longitude, latitude: sighting.latitude),
        sighting.accuracyMeters,
      );
      _hiderLastDrawnPositions[sighting.playerId] = point;
      // Live pings are bright; an old ping fades so it reads as "was here".
      await _drawPingRing(point, sighting.accuracyMeters, live: live);
      await _createGlowMarker(
        manager,
        PolygonService.toPoint(point),
        NexusTheme.hider,
        hollow: true,
        opacity: live ? 1 : 0.4,
      );
    }
    // A hider close enough to catch is visible too, even outside a reveal
    // window — you're already standing next to them.
    for (final candidate in _catchCandidates) {
      if (!seen.add(candidate.hiderId)) {
        continue;
      }
      stillTracked.add(candidate.hiderId);
      final point = _stableGeoPoint(
        _hiderLastDrawnPositions[candidate.hiderId],
        GeoPoint(longitude: candidate.longitude, latitude: candidate.latitude),
        null, // CatchCandidate carries no accuracy figure.
      );
      _hiderLastDrawnPositions[candidate.hiderId] = point;
      await _createGlowMarker(
        manager,
        PolygonService.toPoint(point),
        NexusTheme.hider,
        hollow: true,
      );
    }
    _hiderLastDrawnPositions.removeWhere((id, _) => !stillTracked.contains(id));
    for (final point in _teammates.values) {
      await _createGlowMarker(
        manager,
        PolygonService.toPoint(point),
        NexusTheme.hider,
      );
    }
  }

  /// Ring at the ping's GPS accuracy: the hider is somewhere inside it.
  Future<void> _drawPingRing(
    GeoPoint center,
    double? accuracyMeters, {
    required bool live,
  }) async {
    final manager = _pingRingManager;
    if (manager == null || accuracyMeters == null) {
      return;
    }
    final line = PolygonService.toLineString(
      PolygonService.closedRing(
        _geodesicCircle(center, math.max(accuracyMeters, 5).toDouble()),
      ),
    );
    if (line == null) {
      return;
    }
    await manager.create(
      PolylineAnnotationOptions(
        geometry: line,
        lineColor: NexusTheme.hider.toARGB32(),
        lineWidth: 1.5,
        lineOpacity: live ? 0.7 : 0.3,
      ),
    );
  }

  /// One marker per current seeker — usually one (Hide & Seek), possibly
  /// several (Infected).
  Future<void> _redrawSeekerMarkers() async {
    final glowManager = _seekerMarkerManager;
    final iconManager = _seekerIconManager;
    if (glowManager == null || iconManager == null) {
      return;
    }
    if (!_layerChanged('seekers', [
      for (final s in _seekerSightings.values)
        '${s.seekerId}${s.latitude}${s.longitude}',
    ])) {
      return;
    }
    await glowManager.deleteAll();
    await iconManager.deleteAll();
    final stillTracked = <String>{};
    for (final seeker in _seekerSightings.values) {
      stillTracked.add(seeker.seekerId);
      final point = _stableGeoPoint(
        _seekerLastDrawnPositions[seeker.seekerId],
        GeoPoint(longitude: seeker.longitude, latitude: seeker.latitude),
        null, // SeekerSighting carries no accuracy figure.
      );
      _seekerLastDrawnPositions[seeker.seekerId] = point;
      await _createNavMarker(
        glowManager,
        iconManager,
        PolygonService.toPoint(point),
        NexusTheme.danger,
        180,
      );
    }
    _seekerLastDrawnPositions.removeWhere(
      (id, _) => !stillTracked.contains(id),
    );
  }

  bool _radarBusy = false;
  bool _radarDirty = false;

  /// Moves the radar sweep onto the catch radius on camera moves and location
  /// fixes. Camera events arrive every frame while the map follows the
  /// player, and each measure is a call on Android's main thread, so only one
  /// runs at a time (at most ~20 a second) and extra requests are merged.
  Future<void> _updateRadar() async {
    if (_radarBusy) {
      _radarDirty = true;
      return;
    }
    _radarBusy = true;
    try {
      do {
        _radarDirty = false;
        await _measureRadar();
        await Future<void>.delayed(const Duration(milliseconds: 50));
      } while (_radarDirty && mounted);
    } finally {
      _radarBusy = false;
    }
  }

  Future<void> _measureRadar() async {
    final map = _mapboxMap;
    final location = _myLocation;
    final game = _game;
    if (map == null ||
        location == null ||
        game == null ||
        game.status != 'ACTIVE' ||
        _myPlayer?.isSeeker != true) {
      _radar.value = null;
      return;
    }
    final center = GeoPoint(
      longitude: location.longitude,
      latitude: location.latitude,
    );
    final edge = GeoPoint(
      longitude: location.longitude,
      latitude: location.latitude + game.catchRadiusMeters / 111320.0,
    );
    try {
      final c = await map.pixelForCoordinate(PolygonService.toPoint(center));
      final e = await map.pixelForCoordinate(PolygonService.toPoint(edge));
      if (!mounted) {
        return;
      }
      final origin = Offset(c.x, c.y);
      _radar.value = (
        center: origin,
        radius: (Offset(e.x, e.y) - origin).distance,
      );
    } catch (_) {
      _radar.value = null;
    }
  }

  Future<void> _drawCatchRadius() async {
    unawaited(_updateRadar());
    final manager = _catchRadiusManager;
    if (manager == null) {
      return;
    }
    final location = _myLocation;
    final game = _game;
    if (!_layerChanged('catchRadius', [
      location?.latitude,
      location?.longitude,
      game?.status,
      game?.catchRadiusMeters,
      _myPlayer?.isSeeker,
    ])) {
      return;
    }
    await manager.deleteAll();
    if (location == null ||
        game == null ||
        game.status != 'ACTIVE' ||
        _myPlayer?.isSeeker != true) {
      return;
    }
    final center = GeoPoint(
      longitude: location.longitude,
      latitude: location.latitude,
    );
    final ring = PolygonService.closedRing(
      _geodesicCircle(center, game.catchRadiusMeters),
    );
    final line = PolygonService.toLineString(ring);
    if (line == null) {
      return;
    }
    await manager.create(
      PolylineAnnotationOptions(
        geometry: line,
        lineColor: NexusTheme.danger.toARGB32(),
        lineWidth: 8,
        lineBlur: 6,
        lineOpacity: 0.3,
      ),
    );
    await manager.create(
      PolylineAnnotationOptions(
        geometry: line,
        lineColor: NexusTheme.danger.toARGB32(),
        lineWidth: 1.5,
        lineOpacity: 0.8,
      ),
    );
  }

  List<GeoPoint> _geodesicCircle(
    GeoPoint center,
    double radiusMeters, {
    int segments = 48,
  }) {
    const metersPerDegreeLat = 111320.0;
    final metersPerDegreeLon =
        111320.0 * math.cos(center.latitude * math.pi / 180);
    return [
      for (var i = 0; i < segments; i++)
        () {
          final angle = 2 * math.pi * i / segments;
          final dx = radiusMeters * math.cos(angle);
          final dy = radiusMeters * math.sin(angle);
          return GeoPoint(
            longitude: center.longitude + dx / metersPerDegreeLon,
            latitude: center.latitude + dy / metersPerDegreeLat,
          );
        }(),
    ];
  }

  void _recenter() {
    final location = _myLocation;
    if (location == null) {
      return;
    }
    _viewportController.moveTo(
      CameraViewportState(
        center: PolygonService.toPoint(
          GeoPoint(longitude: location.longitude, latitude: location.latitude),
        ),
        zoom: MapStyleService.defaultZoom,
      ),
      transition: const FlyViewportTransition(
        duration: Duration(milliseconds: 600),
      ),
    );
  }

  Future<void> _zoomBy(double delta) async {
    final map = _mapboxMap;
    if (map == null) {
      return;
    }
    final camera = await map.getCameraState();
    _viewportController.moveTo(
      CameraViewportState(
        center: camera.center,
        zoom: camera.zoom + delta,
        bearing: camera.bearing,
        pitch: camera.pitch,
      ),
      transition: const FlyViewportTransition(
        duration: Duration(milliseconds: 250),
      ),
    );
  }

  Future<void> _resetNorth() async {
    final map = _mapboxMap;
    if (map == null) {
      return;
    }
    final camera = await map.getCameraState();
    _viewportController.moveTo(
      CameraViewportState(
        center: camera.center,
        zoom: camera.zoom,
        bearing: 0,
        pitch: camera.pitch,
      ),
      transition: const FlyViewportTransition(
        duration: Duration(milliseconds: 300),
      ),
    );
  }

  DateTime? get _activeAt {
    final game = _game;
    final startedAt = game?.startedAt;
    if (game == null || startedAt == null) {
      return null;
    }
    return startedAt.add(Duration(seconds: game.hidingDurationSeconds));
  }

  DateTime? get _endAt {
    final activeAt = _activeAt;
    final game = _game;
    if (activeAt == null || game == null) {
      return null;
    }
    return activeAt.add(Duration(seconds: game.matchDurationSeconds));
  }

  bool get _revealActive {
    final game = _game;
    final activeAt = _activeAt;
    if (game == null || activeAt == null) {
      return false;
    }
    final elapsed = _matchNow.difference(activeAt).inSeconds;
    if (elapsed < 0) {
      return false;
    }
    return (elapsed % game.revealIntervalSeconds) < game.revealDurationSeconds;
  }

  /// `acc` own GPS accuracy, `sent` seconds since the last successful
  /// report, `marker` age of the other role's last-known position (seeker
  /// sighting for a hider; freshest hider sighting for a seeker), and the
  /// last report error, if any.
  String _gpsDebugLine() {
    final accuracy = _myLocation?.accuracyMeters;
    final accuracyText = accuracy == null
        ? '—'
        : '${accuracy.toStringAsFixed(0)}m';

    final okAt = _lastReportOkAt;
    final reportAgeText = okAt == null
        ? '—'
        : '${DateTime.now().difference(okAt).inSeconds}s';

    final markerAge = _otherRoleMarkerAgeSeconds;
    final markerText = markerAge == null ? '—' : '${markerAge}s';

    final error = _lastReportError;
    final errorText = error == null
        ? 'none'
        : (error.length > 36 ? '${error.substring(0, 36)}…' : error);

    return 'acc $accuracyText · sent $reportAgeText ago · marker $markerText · $errorText';
  }

  int? get _otherRoleMarkerAgeSeconds {
    if (_myPlayer?.isHider == true && _seekerSightings.isNotEmpty) {
      final newest = _seekerSightings.values
          .map((s) => s.clientTimestamp)
          .reduce((a, b) => a.isAfter(b) ? a : b);
      return DateTime.now().difference(newest).inSeconds;
    }
    if (_myPlayer?.isSeeker == true && _sightings.isNotEmpty) {
      final newest = _sightings
          .map((s) => s.clientTimestamp)
          .reduce((a, b) => a.isAfter(b) ? a : b);
      return DateTime.now().difference(newest).inSeconds;
    }
    return null;
  }

  /// Seconds until the current reveal ends, or until the next one starts.
  int? get _revealSecondsLeft {
    final game = _game;
    final activeAt = _activeAt;
    if (game == null || activeAt == null || game.status != 'ACTIVE') {
      return null;
    }
    final elapsed = _matchNow.difference(activeAt).inSeconds;
    if (elapsed < 0) {
      return null;
    }
    final phase = elapsed % game.revealIntervalSeconds;
    return phase < game.revealDurationSeconds
        ? game.revealDurationSeconds - phase
        : game.revealIntervalSeconds - phase;
  }

  int get _secondsRemaining {
    final game = _game;
    if (game == null) {
      return 0;
    }
    final target = game.status == 'HIDING_PHASE' ? _activeAt : _endAt;
    if (target == null) {
      return 0;
    }
    final remaining = target.difference(_matchNow).inSeconds;
    return remaining < 0 ? 0 : remaining;
  }

  @override
  Widget build(BuildContext context) {
    // No system AppBar during the match — the reference design is a
    // full-bleed tactical map with no title bar at all.
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) {
          unawaited(_confirmLeaveScreen());
        }
      },
      child: Scaffold(body: _buildBody()),
    );
  }

  Future<void> _confirmLeaveScreen() async {
    final leave = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Leave the match screen?'),
        content: const Text(
          'The match keeps running, but you stop sending your location and '
          'will show as disconnected. You can return from Home.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: const Text('Stay'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(context).pop(true),
            child: const Text('Leave'),
          ),
        ],
      ),
    );
    if (leave == true && mounted) {
      context.go('/');
    }
  }

  Widget _homeButton() => OutlinedButton.icon(
    onPressed: () => context.go('/'),
    icon: const Icon(Icons.home_outlined),
    label: const Text('Home'),
  );

  Widget _buildBody() {
    if (_loading) {
      return const Center(child: RadarLoader());
    }
    final error = _error;
    if (error != null) {
      return AppErrorState(
        message: error,
        onRetry: () {
          setState(() {
            _error = null;
            _loading = true;
          });
          unawaited(_bootstrap());
        },
        secondaryAction: _homeButton(),
      );
    }

    final location = _myLocation;
    final center = _initialCenter;
    if (location == null || center == null) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const RadarLoader(),
              const SizedBox(height: 16),
              Text(
                _locationNotice ?? 'Waiting for GPS…',
                textAlign: TextAlign.center,
              ),
              if (_locationErrorKind != null) ...[
                const SizedBox(height: 16),
                Wrap(
                  alignment: WrapAlignment.center,
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    FilledButton(
                      onPressed: _restartLocationStream,
                      child: const Text('Retry'),
                    ),
                    if (_locationErrorKind ==
                        LocationErrorKind.servicesDisabled)
                      OutlinedButton(
                        onPressed: () => ref
                            .read(locationServiceProvider)
                            .openLocationSettings(),
                        child: const Text('Location settings'),
                      )
                    else
                      OutlinedButton(
                        onPressed: () =>
                            ref.read(locationServiceProvider).openAppSettings(),
                        child: const Text('App settings'),
                      ),
                    _homeButton(),
                  ],
                ),
              ],
            ],
          ),
        ),
      );
    }

    final insets = MediaQuery.paddingOf(context);

    return Stack(
      children: [
        MapWidget(
          styleUri: MapStyleService.game,
          viewport: CameraViewportState(
            center: center,
            zoom: MapStyleService.defaultZoom,
          ),
          viewportController: _viewportController,
          onMapCreated: _onMapCreated,
          onCameraChangeListener: (_) => unawaited(_updateRadar()),
          onMapLoadErrorListener: (event) {
            if (mounted) {
              setState(
                () => _locationNotice = 'Map failed to load: ${event.message}',
              );
            }
          },
        ),
        _CatchRadar(spot: _radar),
        Positioned(
          top: insets.top + 10,
          left: 12,
          right: 12,
          child: AnimatedOpacity(
            opacity: _showIntro ? 0 : 1,
            duration: const Duration(milliseconds: 600),
            curve: Curves.easeInOut,
            child: IgnorePointer(
              ignoring: _showIntro,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Flexible(
                        child: _BrandHud(
                          game: _game,
                          myRole: _myPlayer?.role,
                          eliminated: _myPlayer?.isEliminated ?? false,
                          revealActive: _revealActive,
                          secondsRemaining: _secondsRemaining,
                          revealSecondsLeft: _revealSecondsLeft,
                          hidersRemaining: _players
                              .where((p) => p.isHider && p.status == 'ACTIVE')
                              .length,
                          sightingsCount: _sightings.length,
                          lastPingSeconds: _lastPings.isEmpty
                              ? null
                              : _lastPings.values
                                    .map((p) => p.ageSeconds(_serverNow))
                                    .reduce(math.min),
                          locationNotice: _game?.isPaused == true
                              ? 'Paused by the host. Timers are frozen.'
                              : _boundsNotice ?? _locationNotice,
                          visibilityNotice: _visibilityNotice,
                          taskProgress: _taskProgress,
                        ),
                      ),
                      const SizedBox(width: 8),
                      _LegendPanel(
                        myRole: _myPlayer?.role,
                        shown: _showLegend,
                        onToggle: () =>
                            setState(() => _showLegend = !_showLegend),
                      ),
                    ],
                  ),
                  AnimatedSwitcher(
                    duration: const Duration(milliseconds: 200),
                    child: switch (_beingCaught) {
                      final caught? => Padding(
                        key: ValueKey(caught.since),
                        padding: const EdgeInsets.only(top: 8),
                        child: _BeingCaughtWarning(
                          seekerName:
                              _profiles[caught.seekerId]?.displayName ??
                              'The seeker',
                          since: caught.since,
                        ),
                      ),
                      null => const SizedBox.shrink(),
                    },
                  ),
                  AnimatedSwitcher(
                    duration: const Duration(milliseconds: 250),
                    child: _catchBanner == null
                        ? const SizedBox.shrink()
                        : Padding(
                            padding: const EdgeInsets.only(top: 8),
                            child: AppCard(
                              color: NexusTheme.danger.withValues(alpha: 0.92),
                              padding: const EdgeInsets.symmetric(
                                horizontal: 16,
                                vertical: 10,
                              ),
                              child: Row(
                                children: [
                                  const Icon(
                                    Icons.flash_on,
                                    color: NexusTheme.textPrimary,
                                    size: 18,
                                  ),
                                  const SizedBox(width: 8),
                                  Expanded(
                                    child: Text(
                                      _catchBanner!,
                                      style: const TextStyle(
                                        color: NexusTheme.textPrimary,
                                        fontWeight: FontWeight.w700,
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ),
                  ),
                  if (showGpsDebug) ...[
                    const SizedBox(height: 6),
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 8,
                        vertical: 4,
                      ),
                      decoration: BoxDecoration(
                        color: Colors.black.withValues(alpha: 0.55),
                        borderRadius: BorderRadius.circular(6),
                      ),
                      child: Text(
                        _gpsDebugLine(),
                        style: const TextStyle(
                          color: NexusTheme.textPrimary,
                          fontSize: 11,
                        ),
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ),
        ),
        if (_catchCandidates.isNotEmpty)
          Positioned(
            // Between the corner control columns (~56px each side).
            left: 72,
            right: 72,
            bottom: insets.bottom + 16,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                for (final candidate in _catchCandidates)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 8),
                    child: _HoldToCatchButton(
                      key: ValueKey(candidate.hiderId),
                      label:
                          _profiles[candidate.hiderId]?.displayName ?? 'Hider',
                      distanceMeters: candidate.distanceMeters,
                      onCatch: () => _catchHider(candidate.hiderId),
                      onHoldChanged: (holding) => unawaited(
                        ref
                            .read(gameRepositoryProvider)
                            .sendCatchHold(candidate.hiderId, holding: holding),
                      ),
                    ),
                  ),
              ],
            ),
          ),
        if (_openTaskZone case final zone?)
          Positioned(
            left: 72,
            right: 72,
            bottom: insets.bottom + 16,
            child: _TaskCard(
              zoneName: zone.name ?? 'Task',
              kind: zone.kind,
              secondsLeft: zone.id == _taskRunningZoneId && _taskDoneAt != null
                  ? math.max(
                      0,
                      _taskDoneAt!.difference(DateTime.now()).inSeconds,
                    )
                  : null,
              busy: _taskBusy,
              onStart: () => _startTask(zone),
            ),
          ),
        Positioned(
          left: 16,
          bottom: insets.bottom + 16,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (_isHost) ...[
                _GlassSquareButton(
                  icon: _game?.isPaused == true
                      ? Icons.play_arrow_rounded
                      : Icons.pause_rounded,
                  tooltip: _game?.isPaused == true
                      ? 'Resume match'
                      : 'Pause match',
                  onPressed: _pausing ? null : _togglePause,
                ),
                const SizedBox(height: 10),
                _GlassSquareButton(
                  icon: Icons.stop_circle_outlined,
                  tooltip: 'End match',
                  onPressed: _endingMatch ? null : _confirmEndMatch,
                ),
                const SizedBox(height: 10),
              ],
              _GlassSquareButton(
                icon: Icons.navigation_outlined,
                tooltip: 'Reset north',
                onPressed: _resetNorth,
              ),
            ],
          ),
        ),
        Positioned(
          right: 16,
          bottom: insets.bottom + 16,
          child: Column(
            children: [
              _ZoomPill(
                onZoomIn: () => _zoomBy(1),
                onZoomOut: () => _zoomBy(-1),
              ),
              const SizedBox(height: 10),
              _GlassSquareButton(
                icon: Icons.my_location,
                tooltip: 'Recenter',
                onPressed: _recenter,
              ),
            ],
          ),
        ),
        Positioned.fill(
          child: IgnorePointer(
            ignoring: !_showIntro,
            child: AnimatedOpacity(
              opacity: _showIntro ? 1 : 0,
              duration: const Duration(milliseconds: 600),
              curve: Curves.easeInOut,
              child: ColoredBox(
                color: NexusTheme.background.withValues(alpha: 0.85),
                child: Center(
                  child: AnimatedScale(
                    scale: _showIntro ? 1 : 0.35,
                    duration: const Duration(milliseconds: 600),
                    curve: Curves.easeInOutCubic,
                    child: _IntroTimerCard(
                      secondsRemaining: _secondsRemaining,
                      hidingPhase: _game?.status == 'HIDING_PHASE',
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }
}

/// Shown to a hider standing in an unfinished task zone: start the hold,
/// then a countdown while they stay inside.
class _TaskCard extends StatelessWidget {
  const _TaskCard({
    required this.zoneName,
    required this.kind,
    required this.secondsLeft,
    required this.busy,
    required this.onStart,
  });

  final String zoneName;
  final String kind;

  /// Null until the hold has started.
  final int? secondsLeft;
  final bool busy;
  final VoidCallback onStart;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final left = secondsLeft;
    return AppCard(
      padding: const EdgeInsets.all(12),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              const Icon(Icons.flag, color: NexusTheme.warning, size: 20),
              const SizedBox(width: 8),
              Expanded(child: Text(zoneName, style: text.titleMedium)),
            ],
          ),
          const SizedBox(height: 4),
          Text(
            left == null
                ? switch (kind) {
                    'wires' =>
                      'Fix the wiring on your phone while you stay '
                          'inside.',
                    'sort' =>
                      'Sort the colours on your phone while you stay '
                          'inside.',
                    _ => 'Stay inside for 20 seconds to finish this task.',
                  }
                : left > 0
                ? 'Hold here... ${left}s'
                : 'Finishing...',
            style: text.bodySmall,
          ),
          const SizedBox(height: 8),
          if (left == null)
            FilledButton(
              onPressed: busy ? null : onStart,
              child: const Text('Start task'),
            )
          else
            LinearProgressIndicator(
              value: kind == 'hold' ? 1 - left / 21 : null,
              color: NexusTheme.task,
              backgroundColor: NexusTheme.pocket,
            ),
        ],
      ),
    );
  }
}

/// Hold for ~5 continuous seconds to catch a nearby hider. Releasing early
/// cancels the attempt; the server still validates the catch regardless.
class _HoldToCatchButton extends StatefulWidget {
  const _HoldToCatchButton({
    super.key,
    required this.label,
    required this.distanceMeters,
    required this.onCatch,
    required this.onHoldChanged,
  });

  final String label;
  final double distanceMeters;
  final Future<void> Function() onCatch;

  /// Lets the hider's phone warn them while the hold is running.
  final void Function(bool holding) onHoldChanged;

  @override
  State<_HoldToCatchButton> createState() => _HoldToCatchButtonState();
}

class _HoldToCatchButtonState extends State<_HoldToCatchButton>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller = AnimationController(
    vsync: this,
    duration: const Duration(seconds: 5),
  )..addStatusListener(_onStatus);
  bool _busy = false;
  bool _holding = false;

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void _start() {
    if (_busy) {
      return;
    }
    HapticFeedback.mediumImpact();
    setState(() => _holding = true);
    widget.onHoldChanged(true);
    _controller.forward(from: 0);
  }

  void _cancel() {
    if (_busy) {
      return;
    }
    setState(() => _holding = false);
    widget.onHoldChanged(false);
    _controller.reverse();
  }

  Future<void> _onStatus(AnimationStatus status) async {
    if (status != AnimationStatus.completed || _busy) {
      return;
    }
    HapticFeedback.heavyImpact();
    setState(() => _busy = true);
    try {
      await widget.onCatch();
    } catch (error) {
      SoundService.instance.play(Sfx.catchMiss);
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text(_friendlyError(error))));
      }
    } finally {
      widget.onHoldChanged(false);
      if (mounted) {
        setState(() {
          _busy = false;
          _holding = false;
        });
        _controller.value = 0;
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    return Semantics(
      button: true,
      label:
          'Catch ${widget.label}, ${widget.distanceMeters.round()} meters '
          'away. Press and hold for 5 seconds.',
      excludeSemantics: true,
      child: GestureDetector(
        onLongPressStart: (_) => _start(),
        onLongPressEnd: (_) => _cancel(),
        onLongPressCancel: _cancel,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 250),
          curve: Curves.easeInOut,
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
          decoration: BoxDecoration(
            color: NexusTheme.surface,
            borderRadius: BorderRadius.circular(NexusTheme.cardRadius),
            border: Border.all(
              color: _holding ? NexusTheme.danger : NexusTheme.hairline,
              width: _holding ? 1.5 : 1,
            ),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              SizedBox(
                width: 22,
                height: 22,
                child: AnimatedBuilder(
                  animation: _controller,
                  builder: (context, _) => CircularProgressIndicator(
                    strokeWidth: 2,
                    value: _busy ? null : _controller.value,
                    color: NexusTheme.danger,
                    backgroundColor: NexusTheme.hairline,
                  ),
                ),
              ),
              const SizedBox(width: 10),
              Flexible(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      '${widget.label} · ${widget.distanceMeters.round()} m',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: NexusTheme.readout.copyWith(
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    Text(
                      _holding ? 'Keep holding…' : 'Hold 5 s to catch',
                      style: Theme.of(context).textTheme.bodySmall,
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Players see the repository's own message; anything else (a dropped
/// connection, often wrapped in a ParallelWaitError) gets a plain sentence.
String _friendlyError(Object error) =>
    error is LobbyException ? error.message : 'Connection problem. Retrying...';

String _formatClock(int totalSeconds) {
  final minutes = totalSeconds ~/ 60;
  final seconds = totalSeconds % 60;
  return '${minutes.toString().padLeft(2, '0')}:${seconds.toString().padLeft(2, '0')}';
}

/// Big centered countdown shown for ~1s right after the match screen
/// appears, then scaled/faded down into the compact corner HUD.
class _IntroTimerCard extends StatelessWidget {
  const _IntroTimerCard({
    required this.secondsRemaining,
    required this.hidingPhase,
  });

  final int secondsRemaining;
  final bool hidingPhase;

  @override
  Widget build(BuildContext context) {
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(
          NexusTheme.appName,
          style: Theme.of(context).textTheme.titleLarge?.copyWith(
            color: NexusTheme.accent,
            fontWeight: FontWeight.w700,
            letterSpacing: 8,
          ),
        ),
        const SizedBox(height: 12),
        Text(
          _formatClock(secondsRemaining),
          style: NexusTheme.readout.copyWith(
            fontSize: 64,
            fontWeight: FontWeight.w700,
            color: NexusTheme.textPrimary,
          ),
        ),
        const SizedBox(height: 8),
        Text(
          hidingPhase ? 'HIDING PHASE' : 'HUNT BEGINS',
          style: Theme.of(context).textTheme.labelMedium?.copyWith(
            color: NexusTheme.dimText,
            letterSpacing: 3,
            fontWeight: FontWeight.w600,
          ),
        ),
      ],
    );
  }
}

/// Small round button that shows/hides the legend panel — it stays visible
/// so the legend is never permanently lost.
/// Tactical-ops style HUD: brand mark, a short status line, and a large
/// countdown clock — modeled directly on the reference the user provided.
class _BrandHud extends StatelessWidget {
  const _BrandHud({
    required this.game,
    required this.myRole,
    required this.eliminated,
    required this.revealActive,
    required this.secondsRemaining,
    required this.revealSecondsLeft,
    required this.hidersRemaining,
    required this.sightingsCount,
    required this.lastPingSeconds,
    required this.locationNotice,
    required this.visibilityNotice,
    this.taskProgress,
  });

  /// e.g. "Tasks 2/5 · a red one still needed".
  final String? taskProgress;

  final GameRecord? game;
  final String? myRole;
  final bool eliminated;
  final bool revealActive;
  final int secondsRemaining;
  final int? revealSecondsLeft;
  final int hidersRemaining;
  final int sightingsCount;

  /// Age of the freshest remembered ping, for the seeker between reveals.
  final int? lastPingSeconds;
  final String? locationNotice;
  final String? visibilityNotice;

  @override
  Widget build(BuildContext context) {
    final status = game?.status;

    final (subtitle, subtitleColor) = switch (status) {
      'HIDING_PHASE' => (
        myRole == 'SEEKER' ? 'HIDING PHASE' : 'HIDE NOW',
        NexusTheme.warning,
      ),
      'ACTIVE' => (
        eliminated
            ? 'SPECTATING'
            : myRole == 'SEEKER'
            ? (revealActive
                  ? 'HIDERS VISIBLE'
                  : 'HUNTING · $hidersRemaining HIDING')
            : (revealActive ? 'YOU ARE EXPOSED' : 'HIDDEN'),
        eliminated
            ? NexusTheme.dimText
            : (revealActive ? NexusTheme.danger : NexusTheme.accent),
      ),
      _ => ('STARTING', NexusTheme.dimText),
    };

    final clockLabel = status == 'HIDING_PHASE'
        ? 'HIDING ENDS IN'
        : 'MATCH ENDS IN';

    return AppCard(
      color: NexusTheme.glassSurface,
      padding: const EdgeInsets.fromLTRB(12, 10, 12, 10),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            NexusTheme.appName,
            style: Theme.of(context).textTheme.labelLarge?.copyWith(
              fontWeight: FontWeight.w700,
              letterSpacing: 3,
              color: NexusTheme.accent,
            ),
          ),
          const SizedBox(height: 1),
          Text(
            subtitle,
            style: Theme.of(context).textTheme.labelSmall?.copyWith(
              fontSize: 12,
              letterSpacing: 1.5,
              fontWeight: FontWeight.w600,
              color: subtitleColor,
            ),
          ),
          const SizedBox(height: 6),
          const ColoredBox(
            color: NexusTheme.hairline,
            child: SizedBox(height: 1, width: double.infinity),
          ),
          const SizedBox(height: 6),
          Text(
            clockLabel,
            style: Theme.of(context).textTheme.labelSmall?.copyWith(
              fontSize: 11,
              letterSpacing: 1.5,
              color: NexusTheme.dimText,
            ),
          ),
          Text(
            _formatClock(secondsRemaining),
            style: NexusTheme.readout.copyWith(
              fontSize: 26,
              fontWeight: FontWeight.w700,
              color: NexusTheme.accent,
            ),
          ),
          if (revealSecondsLeft != null && !eliminated) ...[
            const SizedBox(height: 2),
            Text(
              '${revealActive ? 'Reveal ends in' : 'Next reveal in'} '
              '${_formatClock(revealSecondsLeft!)}',
              style: Theme.of(context).textTheme.bodySmall?.copyWith(
                color: revealActive
                    ? NexusTheme.danger
                    : NexusTheme.textPrimary,
                fontWeight: FontWeight.w600,
              ),
            ),
          ],
          if (status == 'ACTIVE' && myRole == 'SEEKER' && revealActive) ...[
            const SizedBox(height: 4),
            Text(
              'Sightings: $sightingsCount',
              style: Theme.of(context).textTheme.bodySmall
                  ?.copyWith(fontSize: 12),
            ),
          ],
          if (status == 'ACTIVE' &&
              myRole == 'SEEKER' &&
              !revealActive &&
              lastPingSeconds != null) ...[
            const SizedBox(height: 4),
            Text(
              'Last ping ${_formatClock(lastPingSeconds!)} ago',
              style: Theme.of(context).textTheme.bodySmall
                  ?.copyWith(fontSize: 12),
            ),
          ],
          if (taskProgress != null && status == 'ACTIVE' && !eliminated) ...[
            const SizedBox(height: 4),
            Text(
              taskProgress!,
              style: Theme.of(context).textTheme.bodySmall
                  ?.copyWith(fontSize: 12, fontWeight: FontWeight.w600),
            ),
          ],
          if (visibilityNotice != null) ...[
            const SizedBox(height: 4),
            Text(
              visibilityNotice!,
              style: Theme.of(context).textTheme.bodySmall
                  ?.copyWith(fontSize: 12, color: NexusTheme.danger),
            ),
          ],
          if (locationNotice != null) ...[
            const SizedBox(height: 4),
            Text(
              locationNotice!,
              style: Theme.of(context).textTheme.bodySmall
                  ?.copyWith(fontSize: 12, color: NexusTheme.danger),
            ),
          ],
        ],
      ),
    );
  }
}

/// Static legend explaining the map's markers and zones — "YOU" adapts its
/// color to whichever role you're actually playing this match. The toggle
/// to collapse it lives inside the card itself (its header's close icon);
/// collapsed, it's just a small round button in the same spot.
class _LegendPanel extends StatelessWidget {
  const _LegendPanel({
    required this.myRole,
    required this.shown,
    required this.onToggle,
  });

  final String? myRole;
  final bool shown;
  final VoidCallback onToggle;

  @override
  Widget build(BuildContext context) {
    // YOU is always the sky-blue arrow, matching the self marker on the
    // map — only other seekers are drawn as the red threat triangle.
    const youColor = NexusTheme.you;
    final youRoleLabel = switch (myRole) {
      'SEEKER' => 'SEEKER',
      'HIDER' => 'HIDER',
      _ => '',
    };

    // "YOU" already states your own role — don't also list a separate
    // identical-looking row for it below (that was the "legend isn't
    // accurate" duplicate: a seeker would see a red triangle twice).
    final otherRoleRow = myRole == 'SEEKER'
        ? _LegendRow(
            swatch: _LegendRing(color: NexusTheme.hider),
            label: 'HIDER',
          )
        : _LegendRow(
            swatch: _LegendTriangle(color: NexusTheme.danger),
            label: 'SEEKER',
          );

    final collapsedIcon = IconButton(
      onPressed: onToggle,
      tooltip: 'Show legend',
      padding: const EdgeInsets.all(8),
      constraints: const BoxConstraints(),
      icon: const Icon(Icons.info_outline, size: 16, color: NexusTheme.dimText),
    );

    final panel = Padding(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Text(
                'LEGEND',
                style: Theme.of(context).textTheme.labelSmall?.copyWith(
                  fontSize: 11,
                  letterSpacing: 1.5,
                  fontWeight: FontWeight.w700,
                  color: NexusTheme.dimText,
                ),
              ),
              IconButton(
                onPressed: onToggle,
                tooltip: 'Hide legend',
                padding: EdgeInsets.zero,
                constraints: const BoxConstraints.tightFor(
                  width: 40,
                  height: 40,
                ),
                icon: const Icon(
                  Icons.close,
                  size: 18,
                  color: NexusTheme.dimText,
                ),
              ),
            ],
          ),
          const SizedBox(height: 6),
          _LegendRow(
            swatch: _LegendTriangle(color: youColor),
            label: 'YOU',
            sublabel: youRoleLabel.isEmpty ? null : youRoleLabel,
          ),
          const SizedBox(height: 6),
          otherRoleRow,
          if (myRole == 'HIDER') ...[
            const SizedBox(height: 6),
            const _LegendRow(
              swatch: _LegendDot(color: NexusTheme.hider),
              label: 'OTHER HIDERS',
            ),
          ],
          const SizedBox(height: 6),
          const _LegendRow(
            swatch: _LegendDot(color: NexusTheme.taskRed),
            label: 'RED TASK',
            sublabel: 'SEEKERS SEE IT',
          ),
          if (myRole == 'HIDER') ...[
            const SizedBox(height: 6),
            const _LegendRow(
              swatch: _LegendDot(color: NexusTheme.taskGreen),
              label: 'GREEN TASK',
              sublabel: 'HIDERS ONLY',
            ),
          ],
          const SizedBox(height: 6),
          _LegendRow(
            swatch: _LegendOutlineSquare(color: NexusTheme.accent),
            label: 'PLAYABLE AREA',
          ),
          const SizedBox(height: 6),
          _LegendRow(
            swatch: _LegendFilledSquare(color: NexusTheme.restricted),
            label: 'RESTRICTED',
          ),
        ],
      ),
    );

    // AnimatedContainer eases the background shape between the collapsed
    // round button and the full card; AnimatedCrossFade (which handles its
    // own size interpolation between the two very differently sized
    // children) swaps the actual content.
    return AnimatedContainer(
      duration: const Duration(milliseconds: 250),
      curve: Curves.easeInOut,
      decoration: BoxDecoration(
        color: NexusTheme.glassSurface,
        borderRadius: BorderRadius.circular(shown ? NexusTheme.cardRadius : 18),
      ),
      child: AnimatedCrossFade(
        duration: const Duration(milliseconds: 200),
        crossFadeState: shown
            ? CrossFadeState.showSecond
            : CrossFadeState.showFirst,
        firstChild: collapsedIcon,
        secondChild: panel,
      ),
    );
  }
}

class _LegendRow extends StatelessWidget {
  const _LegendRow({required this.swatch, required this.label, this.sublabel});

  final Widget swatch;
  final String label;
  final String? sublabel;

  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        SizedBox(width: 12, height: 12, child: swatch),
        const SizedBox(width: 6),
        Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              label,
              style: Theme.of(context).textTheme.labelSmall?.copyWith(
                fontSize: 12,
                letterSpacing: 1.2,
                fontWeight: FontWeight.w700,
                color: NexusTheme.textPrimary,
              ),
            ),
            if (sublabel != null)
              Text(
                sublabel!,
                style: Theme.of(context).textTheme.labelSmall?.copyWith(
                  letterSpacing: 1.2,
                  color: NexusTheme.dimText,
                  fontSize: 11,
                ),
              ),
          ],
        ),
      ],
    );
  }
}

/// Matches the on-map nav-triangle marker shape exactly, so the legend
/// icon and the actual marker always look the same.
class _LegendTriangle extends StatelessWidget {
  const _LegendTriangle({required this.color});
  final Color color;

  @override
  Widget build(BuildContext context) {
    return CustomPaint(painter: _TrianglePainter(color));
  }
}

class _TrianglePainter extends CustomPainter {
  _TrianglePainter(this.color);
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final path = Path()
      ..moveTo(size.width / 2, 0)
      ..lineTo(size.width, size.height)
      ..lineTo(0, size.height)
      ..close();
    canvas.drawPath(path, Paint()..color = color);
  }

  @override
  bool shouldRepaint(covariant _TrianglePainter oldDelegate) =>
      oldDelegate.color != color;
}

class _LegendRing extends StatelessWidget {
  const _LegendRing({required this.color});
  final Color color;

  @override
  Widget build(BuildContext context) {
    return DecoratedBox(
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        border: Border.all(color: color, width: 2),
      ),
    );
  }
}

class _LegendDot extends StatelessWidget {
  const _LegendDot({required this.color});
  final Color color;

  @override
  Widget build(BuildContext context) {
    return DecoratedBox(
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        color: color,
        border: Border.all(color: NexusTheme.textPrimary, width: 1.5),
      ),
    );
  }
}

class _LegendOutlineSquare extends StatelessWidget {
  const _LegendOutlineSquare({required this.color});
  final Color color;

  @override
  Widget build(BuildContext context) {
    return DecoratedBox(
      decoration: BoxDecoration(border: Border.all(color: color, width: 2)),
    );
  }
}

class _LegendFilledSquare extends StatelessWidget {
  const _LegendFilledSquare({required this.color});
  final Color color;

  @override
  Widget build(BuildContext context) {
    return DecoratedBox(
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.35),
        border: Border.all(color: color, width: 2),
      ),
    );
  }
}

/// Dark-glass square icon button — bottom-left reset-north / bottom-right
/// recenter controls.
class _GlassSquareButton extends StatelessWidget {
  const _GlassSquareButton({
    required this.icon,
    required this.tooltip,
    required this.onPressed,
  });

  final IconData icon;
  final String tooltip;
  final VoidCallback? onPressed;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: NexusTheme.glassSurface,
      borderRadius: BorderRadius.circular(16),
      child: IconButton(
        onPressed: onPressed,
        tooltip: tooltip,
        icon: Icon(icon, color: NexusTheme.accent),
      ),
    );
  }
}

/// Dark-glass vertical zoom pill with +/- separated by a divider.
class _ZoomPill extends StatelessWidget {
  const _ZoomPill({required this.onZoomIn, required this.onZoomOut});

  final VoidCallback onZoomIn;
  final VoidCallback onZoomOut;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: NexusTheme.glassSurface,
      borderRadius: BorderRadius.circular(16),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          IconButton(
            onPressed: onZoomIn,
            tooltip: 'Zoom in',
            icon: const Icon(Icons.add, color: NexusTheme.accent),
          ),
          const ColoredBox(
            color: NexusTheme.hairline,
            child: SizedBox(height: 1, width: 32),
          ),
          IconButton(
            onPressed: onZoomOut,
            tooltip: 'Zoom out',
            icon: const Icon(Icons.remove, color: NexusTheme.accent),
          ),
        ],
      ),
    );
  }
}

/// A radar sweep turning inside the seeker's catch radius: anyone the beam
/// passes over is close enough to catch. Draws nothing for hiders.
class _CatchRadar extends StatefulWidget {
  const _CatchRadar({required this.spot});

  final ValueListenable<({Offset center, double radius})?> spot;

  @override
  State<_CatchRadar> createState() => _CatchRadarState();
}

class _CatchRadarState extends State<_CatchRadar>
    with SingleTickerProviderStateMixin {
  late final AnimationController _sweep = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 2400),
  );

  @override
  void dispose() {
    _sweep.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final still = MediaQuery.disableAnimationsOf(context);
    return Positioned.fill(
      child: IgnorePointer(
        child: ValueListenableBuilder(
          valueListenable: widget.spot,
          builder: (context, spot, _) {
            if (spot == null || spot.radius < 4) {
              _sweep.stop();
              return const SizedBox.shrink();
            }
            if (!still && !_sweep.isAnimating) {
              _sweep.repeat();
            }
            return CustomPaint(
              painter: _RadarPainter(spot.center, spot.radius, _sweep),
            );
          },
        ),
      ),
    );
  }
}

class _RadarPainter extends CustomPainter {
  _RadarPainter(this.center, this.radius, this.sweep) : super(repaint: sweep);

  final Offset center;
  final double radius;
  final Animation<double> sweep;

  static const _beam = math.pi / 2.5; // width of the fading tail

  @override
  void paint(Canvas canvas, Size size) {
    final colour = NexusTheme.danger;
    final rect = Rect.fromCircle(center: center, radius: radius);
    canvas.drawCircle(
      center,
      radius,
      Paint()..color = colour.withValues(alpha: 0.06),
    );
    canvas.drawCircle(
      center,
      radius / 2,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1
        ..color = colour.withValues(alpha: 0.25),
    );
    final angle = sweep.value * 2 * math.pi;
    canvas.save();
    canvas.translate(center.dx, center.dy);
    canvas.rotate(angle);
    canvas.translate(-center.dx, -center.dy);
    canvas.drawArc(
      rect,
      -_beam,
      _beam,
      true,
      Paint()
        ..shader = SweepGradient(
          startAngle: -_beam,
          endAngle: 0,
          colors: [colour.withValues(alpha: 0), colour.withValues(alpha: 0.38)],
        ).createShader(rect),
    );
    canvas.drawLine(
      center,
      center + Offset(radius, 0),
      Paint()
        ..strokeWidth = 2
        ..strokeCap = StrokeCap.round
        ..color = colour.withValues(alpha: 0.8),
    );
    canvas.restore();
  }

  @override
  bool shouldRepaint(_RadarPainter old) =>
      old.center != center || old.radius != radius;
}

/// Shown to a hider while the seeker holds Catch on them: who, and how long
/// is left before the 5 s hold completes.
class _BeingCaughtWarning extends StatelessWidget {
  const _BeingCaughtWarning({required this.seekerName, required this.since});

  final String seekerName;
  final DateTime since;

  static const _hold = Duration(seconds: 5);

  @override
  Widget build(BuildContext context) {
    final elapsed = DateTime.now().difference(since);
    final start = (elapsed.inMilliseconds / _hold.inMilliseconds).clamp(
      0.0,
      1.0,
    );
    final left = _hold - elapsed;
    return Semantics(
      liveRegion: true,
      label: '$seekerName is catching you. Get out of range.',
      excludeSemantics: true,
      child: AppCard(
        color: NexusTheme.danger,
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            Row(
              children: [
                const Icon(Icons.warning_amber_rounded, color: Colors.white),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    '$seekerName is catching you!',
                    style: const TextStyle(
                      color: Colors.white,
                      fontWeight: FontWeight.w800,
                      fontSize: 16,
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 2),
            const Text(
              'Run! Get out of range before the bar fills.',
              style: TextStyle(color: Colors.white),
            ),
            const SizedBox(height: 10),
            TweenAnimationBuilder<double>(
              tween: Tween(begin: start, end: 1),
              duration: left.isNegative ? Duration.zero : left,
              builder: (context, value, _) => ClipRRect(
                borderRadius: BorderRadius.circular(4),
                child: LinearProgressIndicator(
                  value: value,
                  minHeight: 8,
                  color: Colors.white,
                  backgroundColor: Colors.white.withValues(alpha: 0.3),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
