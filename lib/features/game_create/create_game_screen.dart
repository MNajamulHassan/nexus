import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../app/theme.dart';
import '../../core/game/game_providers.dart';
import '../../core/maps/map_models.dart';
import '../../core/widgets/app_busy_button.dart';
import '../../core/widgets/app_card.dart';
import '../../core/widgets/section_header.dart';
import '../../models/game.dart';
import '../../models/game_config.dart';
import 'game_settings_form.dart';
import '../tutorial/how_to_play.dart';

class CreateGameScreen extends ConsumerStatefulWidget {
  const CreateGameScreen({super.key, this.initialMode = GameMode.hideAndSeek});

  final GameMode initialMode;

  @override
  ConsumerState<CreateGameScreen> createState() => _CreateGameScreenState();
}

class _CreateGameScreenState extends ConsumerState<CreateGameScreen> {
  final _matchDuration = TextEditingController(
    text: '${GameConfig.defaultMatchDurationSeconds}',
  );
  final _hidingDuration = TextEditingController(
    text: '${GameConfig.defaultHidingDurationSeconds}',
  );
  final _catchRadius = TextEditingController(
    text: GameConfig.defaultCatchRadiusMeters.toStringAsFixed(0),
  );
  final _revealInterval = TextEditingController(
    text: '${GameConfig.defaultRevealIntervalSeconds}',
  );
  final _revealDuration = TextEditingController(
    text: '${GameConfig.defaultRevealDurationSeconds}',
  );

  late final GameMode _mode = widget.initialMode;
  // Taunts are not built yet, so there is no toggle for this.
  final bool _tauntsEnabled = GameConfig.defaultTauntsEnabled;
  MapEditorResult? _mapResult;
  String? _status;
  bool _creating = false;

  @override
  void dispose() {
    _matchDuration.dispose();
    _hidingDuration.dispose();
    _catchRadius.dispose();
    _revealInterval.dispose();
    _revealDuration.dispose();
    super.dispose();
  }

  Future<void> _selectPlayArea() async {
    final result = await context.push<MapEditorResult>(
      '/map-editor',
      extra: _mapResult,
    );
    if (!mounted) {
      return;
    }
    if (result == null) {
      setState(() {
        _status = _mapResult == null
            ? 'Play area not selected.'
            : 'Previous play area kept.';
      });
      return;
    }

    setState(() {
      _mapResult = result;
      _status = null;
    });
  }

  Future<void> _createLobby() async {
    FocusScope.of(context).unfocus();

    final config = _tryBuildConfig();
    if (config == null || _creating) {
      return;
    }

    setState(() {
      _creating = true;
      _status = null;
    });

    try {
      final lobby = await ref.read(lobbyServiceProvider).createLobby(config);
      if (!mounted) {
        return;
      }
      context.go('/lobby/${lobby.game.id}');
    } on LobbyException catch (error) {
      if (!mounted) {
        return;
      }
      setState(() {
        _creating = false;
        _status = error.message;
      });
    } catch (error) {
      if (!mounted) {
        return;
      }
      setState(() {
        _creating = false;
        _status = 'Could not create the lobby. $error';
      });
    }
  }

  GameConfig? _tryBuildConfig() {
    final matchDuration = _parsePositiveInt(_matchDuration.text);
    final hidingDuration = _parsePositiveInt(_hidingDuration.text);
    final catchRadius = _parseFiniteDouble(_catchRadius.text);
    final revealInterval = _parsePositiveInt(_revealInterval.text);
    final revealDuration = _parsePositiveInt(_revealDuration.text);
    final mapResult = _mapResult;

    final error = GameConfig.validate(
      mode: _mode,
      matchDurationSeconds: matchDuration,
      hidingDurationSeconds: hidingDuration,
      catchRadiusMeters: catchRadius,
      revealIntervalSeconds: revealInterval,
      revealDurationSeconds: revealDuration,
      playablePolygon: mapResult?.playable.polygon,
      restrictedPolygons: [
        for (final zone in mapResult?.restrictedZones ?? const <GameZone>[])
          zone.polygon,
      ],
    );

    if (error != null) {
      setState(() {
        _status = error;
      });
      return null;
    }

    setState(() {
      _status = null;
    });

    return GameConfig(
      mode: _mode,
      matchDurationSeconds: matchDuration!,
      hidingDurationSeconds: hidingDuration!,
      catchRadiusMeters: catchRadius!,
      revealIntervalSeconds: revealInterval!,
      revealDurationSeconds: revealDuration!,
      tauntsEnabled: _tauntsEnabled,
      playablePolygon: mapResult!.playable.polygon,
      restrictedPolygons: [
        for (final zone in mapResult.restrictedZones) zone.polygon,
      ],
      buildings: mapResult.buildings,
    );
  }

  int? _parsePositiveInt(String raw) {
    return int.tryParse(raw.trim());
  }

  double? _parseFiniteDouble(String raw) {
    return double.tryParse(raw.trim());
  }

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) {
        showHowToPlayOnce(context, GameConfig.modeToWire(_mode));
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final mapResult = _mapResult;

    return Scaffold(
      appBar: AppBar(
        title: Text('New ${GameConfig.modeDisplayName(_mode)} game'),
        actions: [
          IconButton(
            tooltip: 'How to play',
            onPressed: () =>
                showHowToPlay(context, GameConfig.modeToWire(_mode)),
            icon: const Icon(Icons.help_outline_rounded),
          ),
        ],
      ),
      body: ListView(
        padding: NexusTheme.pagePadding,
        children: [
          GameSettingsForm(
            matchDurationController: _matchDuration,
            hidingDurationController: _hidingDuration,
            catchRadiusController: _catchRadius,
            revealIntervalController: _revealInterval,
            revealDurationController: _revealDuration,
          ),
          const SizedBox(height: 20),
          const SectionHeader('Play area', icon: Icons.map_outlined),
          OutlinedButton.icon(
            onPressed: _creating ? null : _selectPlayArea,
            icon: const Icon(Icons.edit_location_alt_outlined),
            label: const Text('Select play area'),
          ),
          const SizedBox(height: 12),
          _PlayAreaSummary(result: mapResult),
          AnimatedCrossFade(
            duration: const Duration(milliseconds: 250),
            crossFadeState: _status != null
                ? CrossFadeState.showFirst
                : CrossFadeState.showSecond,
            firstChild: Padding(
              padding: const EdgeInsets.only(top: 12),
              child: Text(
                _status ?? '',
                style: Theme.of(context).textTheme.bodyMedium
                    ?.copyWith(color: Theme.of(context).colorScheme.error),
              ),
            ),
            secondChild: const SizedBox(width: double.infinity),
          ),
          const SizedBox(height: 24),
          AppBusyButton(
            busy: _creating,
            onPressed: _createLobby,
            child: const Row(
              mainAxisAlignment: MainAxisAlignment.center,
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(Icons.rocket_launch_outlined, size: 20),
                SizedBox(width: 8),
                Flexible(
                  child: Text('Create lobby', overflow: TextOverflow.ellipsis),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _PlayAreaSummary extends StatelessWidget {
  const _PlayAreaSummary({required this.result});

  final MapEditorResult? result;

  @override
  Widget build(BuildContext context) {
    final selected = result != null;
    final color = selected ? NexusTheme.success : NexusTheme.dimText;

    return AppCard(
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(
            selected ? Icons.check_circle_outline : Icons.pending_outlined,
            color: color,
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  selected ? 'Play area selected' : 'No play area yet',
                  style: Theme.of(context).textTheme.titleSmall
                      ?.copyWith(color: color),
                ),
                const SizedBox(height: 6),
                Text(
                  'Playable vertices: ${result?.playable.polygon.vertices.length ?? 0}',
                ),
                const SizedBox(height: 2),
                Text(
                  'Restricted zones: ${result?.restrictedZones.length ?? 0}',
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
