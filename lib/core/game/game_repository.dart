import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:supabase_flutter/supabase_flutter.dart';

import '../../models/game.dart';
import '../../models/game_config.dart';
import '../auth/auth_models.dart';
import '../location/location_models.dart';
import '../maps/map_models.dart';
import '../maps/polygon_service.dart';
import 'lobby_realtime.dart';

class GameRepository {
  GameRepository(this._client);

  final SupabaseClient _client;
  final Map<String, RealtimeChannel> _lobbyChannels = {};

  static String lobbyChannelName(String gameId) => 'lobby:$gameId';
  static String matchChannelName(String gameId) => 'match:$gameId';

  RealtimeChannel? _matchChannel;

  Future<GameRecord> createGame(GameConfig config) async {
    try {
      final raw = await _client.rpc(
        'create_game',
        params: {
          'p_mode': config.modeWireValue,
          'p_hiding_duration_seconds': config.hidingDurationSeconds,
          'p_match_duration_seconds': config.matchDurationSeconds,
          'p_catch_radius_meters': config.catchRadiusMeters,
          'p_reveal_interval_seconds': config.revealIntervalSeconds,
          'p_reveal_duration_seconds': config.revealDurationSeconds,
          'p_taunts_enabled': config.tauntsEnabled,
          'p_settings': <String, dynamic>{},
        },
      );
      return GameRecord.fromRow(_asRow(raw, 'create_game'));
    } on LobbyException {
      rethrow;
    } catch (error) {
      throw _map(error, LobbyErrorKind.create, 'Could not create the lobby.');
    }
  }

  Future<void> replaceGameZones({
    required String gameId,
    required GameConfig config,
  }) async {
    try {
      await _client.rpc(
        'replace_game_zones',
        params: {'p_game_id': gameId, 'p_zones': _zonesPayload(config)},
      );
    } on LobbyException {
      rethrow;
    } catch (error) {
      throw _map(error, LobbyErrorKind.zones, 'Could not save the play area.');
    }
  }

  Future<GamePlayerRecord> joinGame(String joinCode) async {
    if (_client.auth.currentUser == null) {
      throw const LobbyException(
        kind: LobbyErrorKind.auth,
        message: 'You are not signed in. Restart the app and try again.',
      );
    }

    try {
      final raw = await _client.rpc(
        'join_game',
        params: {'p_join_code': joinCode},
      );
      // A wrong code returns null (not an error) so the server can count it.
      if (raw == null) {
        throw const LobbyException(
          kind: LobbyErrorKind.join,
          message: 'No lobby uses that code.',
        );
      }
      final membership = GamePlayerRecord.fromRow(_asRow(raw, 'join_game'));
      await _broadcastLobbyChanged(membership.gameId, 'joined');
      return membership;
    } on LobbyException {
      rethrow;
    } catch (error) {
      throw _mapJoin(error);
    }
  }

  Future<void> leaveGame(String gameId) async {
    if (_client.auth.currentUser == null) {
      throw const LobbyException(
        kind: LobbyErrorKind.auth,
        message: 'You are not signed in. Restart the app and try again.',
      );
    }

    try {
      await _client.rpc('leave_game', params: {'p_game_id': gameId});
      await _broadcastLobbyChanged(gameId, 'left');
    } on LobbyException {
      rethrow;
    } catch (error) {
      throw _mapLeave(error);
    }
  }

  Future<void> cancelLobby(String gameId) async {
    try {
      await _client.rpc('cancel_lobby', params: {'p_game_id': gameId});
      await _broadcastLobbyChanged(gameId, 'cancelled');
    } on LobbyException {
      rethrow;
    } catch (error) {
      throw _map(
        error,
        LobbyErrorKind.cancel,
        'Could not remove the incomplete lobby.',
      );
    }
  }

  /// Host-only. Zones aren't part of this RPC — replaceGameZones stays the
  /// only way to change the play area.
  Future<GameRecord> updateGameSettings({
    required String gameId,
    required GameMode mode,
    required int hidingDurationSeconds,
    required int matchDurationSeconds,
    required double catchRadiusMeters,
    required int revealIntervalSeconds,
    required int revealDurationSeconds,
    required bool tauntsEnabled,
    required String seekerMode,
    String? seekerPlayerId,
  }) async {
    try {
      final raw = await _client.rpc(
        'update_game_settings',
        params: {
          'p_game_id': gameId,
          'p_mode': GameConfig.modeToWire(mode),
          'p_hiding_duration_seconds': hidingDurationSeconds,
          'p_match_duration_seconds': matchDurationSeconds,
          'p_catch_radius_meters': catchRadiusMeters,
          'p_reveal_interval_seconds': revealIntervalSeconds,
          'p_reveal_duration_seconds': revealDurationSeconds,
          'p_taunts_enabled': tauntsEnabled,
          'p_settings': <String, dynamic>{},
          'p_seeker_mode': seekerMode,
          'p_seeker_player_id': seekerPlayerId,
        },
      );
      final game = GameRecord.fromRow(_asRow(raw, 'update_game_settings'));
      await _broadcastLobbyChanged(gameId, 'settings_changed');
      return game;
    } on LobbyException {
      rethrow;
    } catch (error) {
      throw _map(error, LobbyErrorKind.settings, 'Could not save settings.');
    }
  }

  /// Host-only.
  Future<void> kickPlayer(String gameId, String playerId) async {
    try {
      await _client.rpc(
        'kick_player',
        params: {'p_game_id': gameId, 'p_player_id': playerId},
      );
      await _broadcastLobbyChanged(gameId, 'kicked');
    } on LobbyException {
      rethrow;
    } catch (error) {
      throw _map(
        error,
        LobbyErrorKind.settings,
        'Could not remove that player.',
      );
    }
  }

  /// Distinguishes "I was kicked" from "the host cancelled this lobby" once
  /// the games row itself is no longer readable to the caller (kick_player
  /// deletes their game_players row, which is what games_select_host_or_member
  /// keys off of).
  Future<bool> wasKicked(String gameId) async {
    try {
      final raw = await _client.rpc(
        'was_kicked',
        params: {'p_game_id': gameId},
      );
      return raw == true;
    } on LobbyException {
      rethrow;
    } catch (error) {
      throw _map(error, LobbyErrorKind.load, 'Could not check lobby status.');
    }
  }

  Future<GameRecord> fetchGame(String gameId) async {
    try {
      final row = await _client
          .from('games')
          .select()
          .eq('id', gameId)
          .maybeSingle();
      if (row == null) {
        throw const LobbyException(
          kind: LobbyErrorKind.cancel,
          message: 'This lobby was cancelled.',
        );
      }
      return GameRecord.fromRow(row);
    } on LobbyException {
      rethrow;
    } catch (error) {
      throw _map(error, LobbyErrorKind.load, 'Could not load the lobby.');
    }
  }

  /// Server clock minus device clock (round-trip midpoint), or null if
  /// unavailable. Countdowns use it so a wrong phone clock can't skew them.
  Future<Duration?> fetchClockOffset() async {
    try {
      final sent = DateTime.now();
      final raw = await _client.rpc('server_now');
      final received = DateTime.now();
      final midpoint = sent.add(received.difference(sent) ~/ 2);
      return DateTime.parse(raw as String).difference(midpoint);
    } catch (_) {
      return null;
    }
  }

  /// Why the match finished (`all_caught`, `all_infected`, `timeout`,
  /// `no_seekers`, `host_ended`), or null if unknown.
  Future<String?> fetchFinishReason(String gameId) async {
    try {
      final row = await _client
          .from('game_events')
          .select('payload')
          .eq('game_id', gameId)
          .eq('event_type', 'GAME_FINISHED')
          .order('created_at', ascending: false)
          .limit(1)
          .maybeSingle();
      final reason = (row?['payload'] as Map?)?['reason'];
      return reason is String ? reason : null;
    } catch (_) {
      return null; // The headline falls back to player statuses.
    }
  }

  /// A lobby or match the signed-in player is still part of, if any, so
  /// Home can offer to return to it.
  Future<GameRecord?> fetchMyOpenGame() async {
    final userId = _client.auth.currentUser?.id;
    if (userId == null) {
      return null;
    }
    try {
      final row = await _client
          .from('game_players')
          .select('games!inner(*)')
          .eq('player_id', userId)
          .inFilter('games.status', [
            'LOBBY',
            'STARTING',
            'HIDING_PHASE',
            'ACTIVE',
          ])
          .limit(1)
          .maybeSingle();
      final game = row?['games'];
      return game is Map
          ? GameRecord.fromRow(Map<String, dynamic>.from(game))
          : null;
    } catch (_) {
      return null; // Only powers an optional banner.
    }
  }

  Future<GameRecord?> fetchGameOrNull(String gameId) async {
    try {
      final row = await _client
          .from('games')
          .select()
          .eq('id', gameId)
          .maybeSingle();
      if (row == null) {
        return null;
      }
      return GameRecord.fromRow(row);
    } on LobbyException {
      rethrow;
    } catch (error) {
      throw _map(error, LobbyErrorKind.load, 'Could not load the lobby.');
    }
  }

  LobbyRealtimeSubscription subscribeLobby({
    required String gameId,
    required void Function() onChange,
    required void Function() onGameDeleted,
    required void Function(LobbyRealtimeStatus status) onStatus,
  }) {
    final topic = lobbyChannelName(gameId);
    final previous = _lobbyChannels.remove(topic);
    if (previous != null) {
      unawaited(_client.removeChannel(previous));
    }

    final channel = _client
        .channel(topic)
        .onPostgresChanges(
          event: PostgresChangeEvent.all,
          schema: 'public',
          table: 'game_players',
          filter: PostgresChangeFilter(
            type: PostgresChangeFilterType.eq,
            column: 'game_id',
            value: gameId,
          ),
          callback: (_) => onChange(),
        )
        .onPostgresChanges(
          event: PostgresChangeEvent.all,
          schema: 'public',
          table: 'games',
          filter: PostgresChangeFilter(
            type: PostgresChangeFilterType.eq,
            column: 'id',
            value: gameId,
          ),
          callback: (payload) {
            if (payload.eventType == PostgresChangeEvent.delete) {
              onGameDeleted();
            } else {
              onChange();
            }
          },
        )
        .onBroadcast(
          event: 'lobby_changed',
          // Broadcast channels are not authorised per game, so any signed-in
          // client that knows the game id can send on this topic. Never act
          // on the payload itself (e.g. a forged "cancelled"): only treat it
          // as a hint to re-read the lobby. A real cancellation is detected
          // by the reload finding the games row gone.
          callback: (_) => onChange(),
        );

    _lobbyChannels[topic] = channel;
    onStatus(LobbyRealtimeStatus.connecting);
    channel.subscribe((status, error) {
      switch (status) {
        case RealtimeSubscribeStatus.subscribed:
          onStatus(LobbyRealtimeStatus.connected);
        case RealtimeSubscribeStatus.timedOut:
        case RealtimeSubscribeStatus.channelError:
          onStatus(
            error == null
                ? LobbyRealtimeStatus.reconnecting
                : LobbyRealtimeStatus.error,
          );
        case RealtimeSubscribeStatus.closed:
          onStatus(LobbyRealtimeStatus.reconnecting);
      }
    });

    return LobbyRealtimeSubscription(() async {
      _lobbyChannels.remove(topic);
      await _client.removeChannel(channel);
    });
  }

  /// Live "the seeker is holding Catch on you" alerts during a match.
  /// Broadcast topics are not authorised per game, so a forged message can
  /// only show a false warning; the catch itself is always decided by the
  /// attempt_catch RPC.
  LobbyRealtimeSubscription subscribeCatchAlerts({
    required String gameId,
    required void Function(String hiderId, String seekerId, bool holding)
    onAlert,
  }) {
    final channel = _client
        .channel(matchChannelName(gameId))
        .onBroadcast(
          event: 'catch_hold',
          callback: (message) {
            final inner = message['payload'];
            final data = inner is Map ? inner : message;
            final hiderId = data['hider_id'];
            final seekerId = data['seeker_id'];
            final holding = data['holding'];
            if (hiderId is String && seekerId is String && holding is bool) {
              onAlert(hiderId, seekerId, holding);
            }
          },
        );
    channel.subscribe();
    _matchChannel = channel;
    return LobbyRealtimeSubscription(() async {
      if (identical(_matchChannel, channel)) {
        _matchChannel = null;
      }
      await _client.removeChannel(channel);
    });
  }

  /// Tells the hider the seeker started (or stopped) holding Catch on them.
  Future<void> sendCatchHold(String hiderId, {required bool holding}) async {
    final channel = _matchChannel;
    final seekerId = _client.auth.currentUser?.id;
    if (channel == null || seekerId == null) {
      return;
    }
    try {
      await channel.sendBroadcastMessage(
        event: 'catch_hold',
        payload: {
          'hider_id': hiderId,
          'seeker_id': seekerId,
          'holding': holding,
        },
      );
    } catch (_) {
      // Only a warning; the catch still works without it.
    }
  }

  Future<void> _broadcastLobbyChanged(String gameId, String reason) async {
    final topic = lobbyChannelName(gameId);
    final payload = {'reason': reason, 'game_id': gameId};
    final existing = _lobbyChannels[topic];
    if (existing != null) {
      try {
        await existing.sendBroadcastMessage(
          event: 'lobby_changed',
          payload: payload,
        );
      } catch (_) {}
      return;
    }

    final ephemeral = _client.channel(topic);
    try {
      final joined = Completer<void>();
      ephemeral.subscribe((status, error) {
        if (joined.isCompleted) {
          return;
        }
        if (status == RealtimeSubscribeStatus.subscribed) {
          joined.complete();
        } else if (status == RealtimeSubscribeStatus.channelError ||
            status == RealtimeSubscribeStatus.timedOut) {
          joined.completeError(error ?? status);
        }
      });
      await joined.future.timeout(const Duration(seconds: 2));
      await ephemeral.sendBroadcastMessage(
        event: 'lobby_changed',
        payload: payload,
      );
    } catch (_) {
      // Postgres changes or the lobby poll still refresh other devices.
    } finally {
      await _client.removeChannel(ephemeral);
    }
  }

  Future<List<GamePlayerRecord>> fetchPlayers(String gameId) async {
    try {
      final rows = await _client
          .from('game_players')
          .select()
          .eq('game_id', gameId)
          .order('joined_at');
      return [
        for (final row in rows as List<dynamic>)
          GamePlayerRecord.fromRow(Map<String, dynamic>.from(row as Map)),
      ];
    } on LobbyException {
      rethrow;
    } catch (error) {
      throw _map(error, LobbyErrorKind.load, 'Could not load lobby players.');
    }
  }

  Future<Map<String, PlayerProfile>> fetchProfiles(Iterable<String> ids) async {
    final unique = ids.toSet().toList();
    if (unique.isEmpty) {
      return const {};
    }

    try {
      final rows = await _client
          .from('profiles')
          .select()
          .inFilter('id', unique);
      return {
        for (final row in rows as List<dynamic>)
          (row as Map)['id'] as String: PlayerProfile.fromRow(
            Map<String, dynamic>.from(row),
          ),
      };
    } on LobbyException {
      rethrow;
    } catch (error) {
      throw _map(error, LobbyErrorKind.load, 'Could not load player names.');
    }
  }

  Future<GameRecord> startGame(String gameId) async {
    try {
      final raw = await _client.rpc(
        'start_game',
        params: {'p_game_id': gameId},
      );
      final game = GameRecord.fromRow(_asRow(raw, 'start_game'));
      await _broadcastLobbyChanged(gameId, 'started');
      return game;
    } on LobbyException {
      rethrow;
    } catch (error) {
      throw _map(error, LobbyErrorKind.match, 'Could not start the match.');
    }
  }

  Future<GameRecord> syncMatchState(String gameId) async {
    try {
      final raw = await _client.rpc(
        'sync_match_state',
        params: {'p_game_id': gameId},
      );
      return GameRecord.fromRow(_asRow(raw, 'sync_match_state'));
    } on LobbyException {
      rethrow;
    } catch (error) {
      throw _map(error, LobbyErrorKind.match, 'Could not sync the match.');
    }
  }

  /// Host-only. Freezes (or unfreezes) the match clock for everyone.
  Future<GameRecord> setPaused(String gameId, {required bool paused}) async {
    final rpc = paused ? 'pause_game' : 'resume_game';
    try {
      final raw = await _client.rpc(rpc, params: {'p_game_id': gameId});
      return GameRecord.fromRow(_asRow(raw, rpc));
    } on LobbyException {
      rethrow;
    } catch (error) {
      throw _map(error, LobbyErrorKind.match, 'Could not pause the match.');
    }
  }

  /// Host-only. Ends a running match immediately (reason `host_ended`).
  Future<GameRecord> endGame(String gameId) async {
    try {
      final raw = await _client.rpc('end_game', params: {'p_game_id': gameId});
      return GameRecord.fromRow(_asRow(raw, 'end_game'));
    } on LobbyException {
      rethrow;
    } catch (error) {
      throw _map(error, LobbyErrorKind.match, 'Could not end the match.');
    }
  }

  Future<List<CatchCandidate>> fetchCatchCandidates(String gameId) async {
    try {
      final rows = await _client.rpc(
        'fetch_catch_candidates',
        params: {'p_game_id': gameId},
      );
      return [
        for (final row in rows as List<dynamic>)
          CatchCandidate.fromRow(Map<String, dynamic>.from(row as Map)),
      ];
    } on LobbyException {
      rethrow;
    } catch (error) {
      throw _map(error, LobbyErrorKind.match, 'Could not check for catches.');
    }
  }

  Future<GameRecord> attemptCatch(String gameId, String hiderId) async {
    try {
      final raw = await _client.rpc(
        'attempt_catch',
        params: {'p_game_id': gameId, 'p_hider_id': hiderId},
      );
      // Failed attempts come back as {"error": ...} (not raised) so the
      // server's cooldown write survives.
      if (raw is Map && raw['error'] is String) {
        throw LobbyException(
          kind: LobbyErrorKind.match,
          message: raw['error'] as String,
        );
      }
      return GameRecord.fromRow(_asRow(raw, 'attempt_catch'));
    } on LobbyException {
      rethrow;
    } catch (error) {
      throw _map(error, LobbyErrorKind.match, 'Could not catch that player.');
    }
  }

  /// Starts (or restarts) the hold timer for a task zone the hider is
  /// standing in. Returns how long they must stay.
  Future<Duration> startTask(String gameId, String zoneId) async {
    final raw = await _taskRpc('start_task', gameId, zoneId);
    return Duration(seconds: (raw['hold_seconds'] as num).toInt());
  }

  /// Finishes a task once the hold time has passed. The server re-checks
  /// that the hider is still inside.
  Future<void> completeTask(String gameId, String zoneId) =>
      _taskRpc('complete_task', gameId, zoneId);

  Future<Map<String, dynamic>> _taskRpc(
    String rpc,
    String gameId,
    String zoneId,
  ) async {
    try {
      final raw = await _client.rpc(
        rpc,
        params: {'p_game_id': gameId, 'p_zone_id': zoneId},
      );
      final row = _asRow(raw, rpc);
      if (row['error'] is String) {
        throw LobbyException(
          kind: LobbyErrorKind.match,
          message: row['error'] as String,
        );
      }
      return row;
    } on LobbyException {
      rethrow;
    } catch (error) {
      throw _map(error, LobbyErrorKind.match, 'Could not update the task.');
    }
  }

  /// Every finished task in the match, oldest first. Public to all players:
  /// seekers are alerted from it.
  Future<List<TaskCompletion>> fetchTaskCompletions(String gameId) async {
    try {
      final rows = await _client
          .from('game_events')
          .select('id, player_id, payload')
          .eq('game_id', gameId)
          .eq('event_type', 'TASK_COMPLETED')
          .order('created_at');
      return [
        for (final row in rows)
          TaskCompletion(
            eventId: row['id'] as String,
            playerId: row['player_id'] as String?,
            zoneId: (row['payload'] as Map)['zone_id'] as String,
            zoneName: (row['payload'] as Map)['zone_name'] as String?,
            color: (row['payload'] as Map)['color'] as String?,
          ),
      ];
    } catch (error) {
      throw _map(error, LobbyErrorKind.match, 'Could not load tasks.');
    }
  }

  /// The other hiders still in play, for a hider's own map. The server
  /// returns nothing to anyone who isn't an active hider.
  Future<Map<String, GeoPoint>> fetchHiderTeammates(String gameId) async {
    final rows = await _client.rpc(
      'fetch_hider_teammates',
      params: {'p_game_id': gameId},
    );
    return {
      for (final row in rows as List<dynamic>)
        row['player_id'] as String: GeoPoint(
          latitude: (row['latitude'] as num).toDouble(),
          longitude: (row['longitude'] as num).toDouble(),
        ),
    };
  }

  /// Every current seeker visible to a hider — usually one (Hide & Seek),
  /// possibly several (Infected, once more than one player has role
  /// SEEKER).
  Future<List<SeekerSighting>> fetchSeekerLocation(String gameId) async {
    try {
      final raw = await _client.rpc(
        'fetch_seeker_location',
        params: {'p_game_id': gameId},
      );
      return [
        for (final row in raw as List<dynamic>)
          SeekerSighting.fromRow(Map<String, dynamic>.from(row as Map)),
      ];
    } on LobbyException {
      rethrow;
    } catch (error) {
      throw _map(
        error,
        LobbyErrorKind.match,
        'Could not load seeker location.',
      );
    }
  }

  Future<List<HiderSighting>> fetchSeekerView(String gameId) async {
    try {
      final rows = await _client.rpc(
        'fetch_seeker_view',
        params: {'p_game_id': gameId},
      );
      return [
        for (final row in rows as List<dynamic>)
          HiderSighting.fromRow(Map<String, dynamic>.from(row as Map)),
      ];
    } on LobbyException {
      rethrow;
    } catch (error) {
      throw _map(error, LobbyErrorKind.match, 'Could not load sightings.');
    }
  }

  Future<void> reportLocation(String gameId, AppLocation location) async {
    final accuracy = location.accuracyMeters;
    if (accuracy == null || accuracy > 100) {
      return;
    }
    try {
      await _client.rpc(
        'upsert_player_location',
        params: {
          'p_game_id': gameId,
          'p_latitude': location.latitude,
          'p_longitude': location.longitude,
          'p_accuracy_meters': accuracy,
          'p_heading': location.headingDegrees,
          'p_speed': location.speedMetersPerSecond,
          'p_client_timestamp': location.timestamp.toUtc().toIso8601String(),
        },
      );
    } on LobbyException {
      rethrow;
    } catch (error) {
      throw _map(error, LobbyErrorKind.match, 'Could not report location.');
    }
  }

  Future<List<GameZone>> fetchZones(String gameId) async {
    try {
      final rows = await _client.rpc(
        'fetch_game_zones',
        params: {'p_game_id': gameId},
      );
      final zones = <GameZone>[];
      for (final row in rows as List<dynamic>) {
        final map = Map<String, dynamic>.from(row as Map);
        final type = switch (map['type'] as String?) {
          'PLAYABLE' => ZoneType.playable,
          'RESTRICTED' => ZoneType.restricted,
          'TASK' => ZoneType.task,
          _ => null,
        };
        if (type == null) {
          continue;
        }
        final vertices = _verticesFromGeoJson(map['geojson'] as String);
        zones.add(
          GameZone(
            id: map['id'] as String,
            type: type,
            polygon: MapPolygon(id: map['id'] as String, vertices: vertices),
            name: map['name'] as String?,
            color: map['color'] as String?,
            kind: map['kind'] as String? ?? 'hold',
          ),
        );
      }
      return zones;
    } on LobbyException {
      rethrow;
    } catch (error) {
      throw _map(error, LobbyErrorKind.match, 'Could not load the play area.');
    }
  }

  List<GeoPoint> _verticesFromGeoJson(String geojson) {
    final decoded = jsonDecode(geojson) as Map<String, dynamic>;
    final rings = decoded['coordinates'] as List<dynamic>;
    final ring = (rings.first as List<dynamic>).map((pair) {
      final coords = pair as List<dynamic>;
      return GeoPoint(
        longitude: (coords[0] as num).toDouble(),
        latitude: (coords[1] as num).toDouble(),
      );
    }).toList();
    if (ring.length > 1 &&
        ring.first.longitude == ring.last.longitude &&
        ring.first.latitude == ring.last.latitude) {
      ring.removeLast();
    }
    return ring;
  }

  List<Map<String, dynamic>> _zonesPayload(GameConfig config) {
    return [
      {
        'type': 'PLAYABLE',
        'name': 'Playable area',
        'geometry': PolygonService.toGeoJsonPolygon(
          config.playablePolygon.vertices,
        ),
        'rules': <String, dynamic>{},
      },
      for (var i = 0; i < config.restrictedPolygons.length; i++)
        {
          'type': 'RESTRICTED',
          'name': 'Restricted ${i + 1}',
          'geometry': PolygonService.toGeoJsonPolygon(
            config.restrictedPolygons[i].vertices,
          ),
          'rules': <String, dynamic>{},
        },
      // Not stored as zones: the server only uses them to place task zones.
      for (final outline in config.buildings)
        {
          'type': 'BUILDING',
          'geometry': PolygonService.toGeoJsonPolygon(outline),
        },
    ];
  }

  Map<String, dynamic> _asRow(dynamic raw, String rpc) {
    if (raw is Map<String, dynamic>) {
      return raw;
    }
    if (raw is Map) {
      return Map<String, dynamic>.from(raw);
    }
    if (raw is List && raw.isNotEmpty) {
      return _asRow(raw.first, rpc);
    }
    throw LobbyException(
      kind: LobbyErrorKind.create,
      message: '$rpc did not return a game row.',
    );
  }

  /// Distinguishes "couldn't reach the server at all" (host unreachable /
  /// connection refused — e.g. a paused Supabase project) from a plain
  /// request timeout, since both used to collapse into the same generic
  /// message and were impossible to tell apart on-screen.
  LobbyException? _networkException(Object error) {
    if (error is SocketException) {
      return const LobbyException(
        kind: LobbyErrorKind.network,
        message:
            'Could not reach the server at all. Check your connection, or '
            'whether the Supabase project is paused.',
      );
    }
    if (error is TimeoutException) {
      return const LobbyException(
        kind: LobbyErrorKind.network,
        message: 'Request timed out. Check your connection and try again.',
      );
    }
    return null;
  }

  LobbyException _map(Object error, LobbyErrorKind kind, String fallback) {
    final network = _networkException(error);
    if (network != null) {
      return network;
    }
    if (error is PostgrestException) {
      final detail = error.message.trim();
      return LobbyException(
        kind: kind,
        message: detail.isEmpty ? fallback : '$fallback $detail',
      );
    }
    return LobbyException(kind: kind, message: '$fallback $error');
  }

  LobbyException _mapJoin(Object error) {
    final network = _networkException(error);
    if (network != null) {
      return network;
    }

    if (error is PostgrestException) {
      final detail = error.message.toLowerCase();
      if (detail.contains('not authenticated') ||
          detail.contains('profile required')) {
        return const LobbyException(
          kind: LobbyErrorKind.auth,
          message: 'You are not signed in. Restart the app and try again.',
        );
      }
      if (detail.contains('not found')) {
        return const LobbyException(
          kind: LobbyErrorKind.join,
          message: 'No lobby uses that code.',
        );
      }
      if (detail.contains('not joinable')) {
        return const LobbyException(
          kind: LobbyErrorKind.join,
          message: 'That lobby has already started.',
        );
      }
      final message = error.message.trim();
      return LobbyException(
        kind: LobbyErrorKind.join,
        message: message.isEmpty ? 'Could not join the lobby.' : message,
      );
    }

    return LobbyException(
      kind: LobbyErrorKind.join,
      message: 'Could not join the lobby. $error',
    );
  }

  LobbyException _mapLeave(Object error) {
    final network = _networkException(error);
    if (network != null) {
      return network;
    }
    if (error is PostgrestException) {
      final detail = error.message.toLowerCase();
      if (detail.contains('not authenticated')) {
        return const LobbyException(
          kind: LobbyErrorKind.auth,
          message: 'You are not signed in. Restart the app and try again.',
        );
      }
      if (detail.contains('host cannot leave')) {
        return const LobbyException(
          kind: LobbyErrorKind.cancel,
          message: 'Hosts cancel the lobby instead of leaving.',
        );
      }
      if (detail.contains('after the match')) {
        return const LobbyException(
          kind: LobbyErrorKind.join,
          message: 'Cannot leave after the match has started.',
        );
      }
      final message = error.message.trim();
      return LobbyException(
        kind: LobbyErrorKind.load,
        message: message.isEmpty ? 'Could not leave the lobby.' : message,
      );
    }
    return LobbyException(
      kind: LobbyErrorKind.load,
      message: 'Could not leave the lobby. $error',
    );
  }
}
