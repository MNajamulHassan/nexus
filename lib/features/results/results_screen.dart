import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../app/theme.dart';
import '../../core/audio/sound_service.dart';
import '../../core/auth/auth_models.dart';
import '../../core/auth/identity_providers.dart';
import '../../core/game/game_providers.dart';
import '../../core/widgets/app_card.dart';
import '../../core/widgets/app_error_state.dart';
import '../../core/widgets/radar_loader.dart';
import '../../models/game.dart';
import '../../models/game_config.dart';

class ResultsScreen extends ConsumerStatefulWidget {
  const ResultsScreen({super.key, required this.gameId});

  final String gameId;

  @override
  ConsumerState<ResultsScreen> createState() => _ResultsScreenState();
}

class _ResultsScreenState extends ConsumerState<ResultsScreen> {
  bool _loading = true;
  bool _endSoundPlayed = false;
  String? _error;
  GameRecord? _game;
  List<GamePlayerRecord> _players = const [];
  Map<String, PlayerProfile> _profiles = const {};
  String? _reason;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _load());
  }

  Future<void> _load() async {
    try {
      final repo = ref.read(gameRepositoryProvider);
      final game = await repo.fetchGame(widget.gameId);
      final players = await repo.fetchPlayers(widget.gameId);
      final profiles = await repo.fetchProfiles([
        for (final player in players) player.playerId,
      ]);
      final reason = await repo.fetchFinishReason(widget.gameId);
      if (!mounted) {
        return;
      }
      setState(() {
        _game = game;
        _players = players;
        _profiles = profiles;
        _reason = reason;
        _loading = false;
      });
    } catch (error) {
      if (!mounted) {
        return;
      }
      setState(() {
        _loading = false;
        _error = error is LobbyException
            ? error.message
            : 'Could not load the results. Check your connection.';
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('Results'),
        automaticallyImplyLeading: false,
      ),
      body: _buildBody(context),
    );
  }

  Widget _buildBody(BuildContext context) {
    if (_loading) {
      return const Center(child: RadarLoader());
    }
    final error = _error;
    if (error != null) {
      return AppErrorState(
        message: error,
        secondaryAction: OutlinedButton.icon(
          onPressed: () => context.go('/'),
          icon: const Icon(Icons.home_outlined),
          label: const Text('Back to home'),
        ),
      );
    }

    final game = _game!;
    final startedAt = game.startedAt;
    final activeAt = startedAt?.add(
      Duration(seconds: game.hidingDurationSeconds),
    );
    final endedAt = game.endedAt ?? DateTime.now();

    final hidersRemaining = _players
        .where((p) => p.isHider && p.status == 'ACTIVE')
        .length;
    final isInfected = game.mode == GameMode.infected;
    // The server's finish reason wins: player statuses alone can't tell a
    // host-ended match or a no-seeker finish from a timeout.
    final bool? seekerWon = switch (_reason) {
      'all_caught' || 'all_infected' => true,
      'timeout' || 'no_seekers' || 'tasks_done' => false,
      'host_ended' || 'abandoned' => null,
      _ => hidersRemaining == 0,
    };
    final userId = ref.watch(playerIdentityProvider).value?.userId;
    final me = _players.where((p) => p.playerId == userId).firstOrNull;
    // In both modes the final seeker side wins together, as do the hiders.
    final bool? iWon = seekerWon == null || me == null
        ? null
        : seekerWon == me.isSeeker;
    if (!_endSoundPlayed && iWon != null) {
      _endSoundPlayed = true;
      SoundService.instance.play(iWon ? Sfx.win : Sfx.lose);
    }
    final anyDisconnected = _players.any((p) => p.isHider && p.isDisconnected);
    final color = switch (seekerWon) {
      true => NexusTheme.danger,
      false => NexusTheme.success,
      null => NexusTheme.accent,
    };
    final title = switch (seekerWon) {
      null => 'Match ended',
      true => isInfected ? 'Seekers infected everyone' : 'Seeker wins',
      false => isInfected ? 'Hiders survived' : 'Hiders win',
    };
    final subtitle = switch (_reason) {
      'host_ended' => 'The host ended the match early.',
      'no_seekers' => 'No seeker was left in the match.',
      'tasks_done' => 'The hiders finished their tasks.',
      'abandoned' => 'Everyone left before the match ended.',
      _ when seekerWon == true =>
        anyDisconnected
            ? 'No hiders are left in the match.'
            : isInfected
            ? 'No hiders remain.'
            : 'Every hider was caught.',
      _ =>
        isInfected
            ? 'Time ran out before every hider was infected.'
            : 'Time ran out before all hiders were caught.',
    };

    return ListView(
      padding: NexusTheme.pagePadding,
      children: [
        AppCard(
          child: Column(
            children: [
              Icon(Icons.emoji_events_outlined, size: 40, color: color),
              const SizedBox(height: 8),
              if (iWon != null)
                Text(
                  iWon ? 'YOU WON' : 'YOU LOST',
                  style: Theme.of(context).textTheme.labelLarge?.copyWith(
                    letterSpacing: 2,
                    fontWeight: FontWeight.w700,
                    color: iWon ? NexusTheme.success : NexusTheme.dimText,
                  ),
                ),
              Text(
                title,
                style: Theme.of(context).textTheme.headlineSmall
                    ?.copyWith(color: color, fontWeight: FontWeight.w700),
              ),
              const SizedBox(height: 4),
              Text(
                subtitle,
                textAlign: TextAlign.center,
                style: Theme.of(context).textTheme.bodyMedium,
              ),
            ],
          ),
        ),
        const SizedBox(height: 24),
        if (isInfected)
          ..._buildInfectedLists(context, activeAt, endedAt)
        else
          ..._buildHideAndSeekLists(context, seekerWon, activeAt, endedAt),
        const SizedBox(height: 24),
        FilledButton.icon(
          onPressed: () {
            context.go('/');
            context.push('/create-game');
          },
          icon: const Icon(Icons.replay),
          label: const Text('New game'),
        ),
        const SizedBox(height: 12),
        OutlinedButton.icon(
          onPressed: () => context.go('/'),
          icon: const Icon(Icons.home_outlined),
          label: const Text('Back to home'),
        ),
      ],
    );
  }

  List<Widget> _buildHideAndSeekLists(
    BuildContext context,
    bool? seekerWon,
    DateTime? activeAt,
    DateTime endedAt,
  ) {
    final seeker = _players.where((p) => p.isSeeker).firstOrNull;
    final hiders = [..._players.where((p) => p.isHider)]
      ..sort((a, b) {
        final survivedA = _survivedSeconds(a, activeAt, endedAt);
        final survivedB = _survivedSeconds(b, activeAt, endedAt);
        return survivedB.compareTo(survivedA);
      });

    return [
      if (seeker != null) ...[
        Text('Seeker', style: Theme.of(context).textTheme.titleMedium),
        const SizedBox(height: 8),
        _PlayerTile(
          score: seeker.score,
          name: _profiles[seeker.playerId]?.displayName ?? 'Player',
          subtitle: switch (seekerWon) {
            true => 'Caught everyone',
            false =>
              _reason == 'tasks_done'
                  ? 'Hiders finished their tasks'
                  : 'Hiders held out',
            null => 'Match ended early',
          },
          icon: Icons.search,
        ),
        const SizedBox(height: 24),
      ],
      Text(
        'Hiders (${hiders.length})',
        style: Theme.of(context).textTheme.titleMedium,
      ),
      const SizedBox(height: 8),
      for (final hider in hiders)
        Padding(
          padding: const EdgeInsets.only(bottom: 8),
          child: _PlayerTile(
            score: hider.score,
            name: _profiles[hider.playerId]?.displayName ?? 'Player',
            subtitle: hider.caughtAt != null
                ? 'Caught after ${_formatDuration(_survivedSeconds(hider, activeAt, endedAt))}'
                : uncaughtHiderLabel(
                    reason: _reason,
                    disconnected: hider.isDisconnected,
                    seconds: _survivedSeconds(hider, activeAt, endedAt),
                  ),
            icon: hider.caughtAt != null ? Icons.flash_on : Icons.verified_user,
          ),
        ),
    ];
  }

  List<Widget> _buildInfectedLists(
    BuildContext context,
    DateTime? activeAt,
    DateTime endedAt,
  ) {
    // Original seeker (never infected, caughtAt null) first, then whoever
    // was infected earliest.
    final seekers = [..._players.where((p) => p.isSeeker)]
      ..sort((a, b) {
        if (a.caughtAt == null) {
          return b.caughtAt == null ? 0 : -1;
        }
        if (b.caughtAt == null) {
          return 1;
        }
        return a.caughtAt!.compareTo(b.caughtAt!);
      });
    final survivors = _players.where((p) => p.isHider).toList();

    return [
      Text(
        'Seekers (${seekers.length})',
        style: Theme.of(context).textTheme.titleMedium,
      ),
      const SizedBox(height: 8),
      for (final seeker in seekers)
        Padding(
          padding: const EdgeInsets.only(bottom: 8),
          child: _PlayerTile(
            score: seeker.score,
            name: _profiles[seeker.playerId]?.displayName ?? 'Player',
            subtitle: seeker.caughtAt == null
                ? 'Original seeker'
                : 'Infected after ${_formatDuration(_survivedSeconds(seeker, activeAt, endedAt))}',
            icon: seeker.caughtAt == null
                ? Icons.search
                : Icons.coronavirus_outlined,
          ),
        ),
      const SizedBox(height: 24),
      Text(
        'Survivors (${survivors.length})',
        style: Theme.of(context).textTheme.titleMedium,
      ),
      const SizedBox(height: 8),
      for (final hider in survivors)
        Padding(
          padding: const EdgeInsets.only(bottom: 8),
          child: _PlayerTile(
            score: hider.score,
            name: _profiles[hider.playerId]?.displayName ?? 'Player',
            subtitle: uncaughtHiderLabel(
              reason: _reason,
              disconnected: hider.isDisconnected,
              seconds: _survivedSeconds(hider, activeAt, endedAt),
            ),
            icon: Icons.verified_user,
          ),
        ),
    ];
  }

  int _survivedSeconds(
    GamePlayerRecord player,
    DateTime? activeAt,
    DateTime endedAt,
  ) {
    if (activeAt == null) {
      return 0;
    }
    final end = player.caughtAt ?? endedAt;
    final seconds = end.difference(activeAt).inSeconds;
    return seconds < 0 ? 0 : seconds;
  }
}

class _PlayerTile extends StatelessWidget {
  const _PlayerTile({
    required this.name,
    required this.subtitle,
    required this.icon,
    this.score,
  });

  final String name;
  final String subtitle;
  final IconData icon;
  final int? score;

  @override
  Widget build(BuildContext context) {
    return AppCard(
      padding: EdgeInsets.zero,
      child: ListTile(
        leading: Icon(icon, color: NexusTheme.accent),
        title: Text(name),
        subtitle: Text(subtitle),
        trailing: score == null
            ? null
            : Text(
                '$score pts',
                style: Theme.of(context).textTheme.titleMedium,
              ),
      ),
    );
  }
}

/// What a hider who was never caught gets on Results. Only a match that
/// ran out of time is "survived the whole match"; a host ending it early or
/// a task win cuts it short.
String uncaughtHiderLabel({
  required String? reason,
  required bool disconnected,
  required int seconds,
}) {
  if (disconnected) {
    return 'Disconnected';
  }
  return switch (reason) {
    'timeout' => 'Survived the whole match',
    'host_ended' when seconds == 0 => 'Not caught · ended before the hunt',
    'host_ended' => 'Not caught · host ended it at ${_formatDuration(seconds)}',
    _ => 'Not caught in ${_formatDuration(seconds)}',
  };
}

String _formatDuration(int seconds) {
  final minutes = seconds ~/ 60;
  final remaining = seconds % 60;
  if (minutes <= 0) {
    return '${remaining}s';
  }
  return '${minutes}m ${remaining}s';
}

extension<T> on Iterable<T> {
  T? get firstOrNull => isEmpty ? null : first;
}
