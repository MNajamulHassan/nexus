import 'package:flutter/material.dart';

import '../../app/theme.dart';
import '../../core/widgets/app_card.dart';
import '../../core/widgets/section_header.dart';
import '../../models/game_config.dart';

/// Mode/Timing/Catch radius/Reveal windows fields shared by Create Game and
/// the lobby's Edit Settings sheet. Zones and seeker selection are not part
/// of this widget — each caller handles those itself.
class GameSettingsForm extends StatelessWidget {
  const GameSettingsForm({
    super.key,
    required this.mode,
    required this.onModeChanged,
    required this.matchDurationController,
    required this.hidingDurationController,
    required this.catchRadiusController,
    required this.revealIntervalController,
    required this.revealDurationController,
    this.enabled = true,
  });

  final GameMode mode;
  final ValueChanged<GameMode> onModeChanged;
  final TextEditingController matchDurationController;
  final TextEditingController hidingDurationController;
  final TextEditingController catchRadiusController;
  final TextEditingController revealIntervalController;
  final TextEditingController revealDurationController;
  final bool enabled;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const SectionHeader('Mode', icon: Icons.sports_esports_outlined),
        // IntrinsicHeight gives the Row a concrete height before stretch is
        // applied (same reasoning as the lobby's join-code/mode-card Row);
        // stretch is what makes both cards match height despite their
        // subtitles being different lengths.
        IntrinsicHeight(
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Expanded(
                child: _ModeCard(
                  title: 'Hide & Seek',
                  subtitle: 'Hiders vs Seekers',
                  icon: Icons.visibility_off_outlined,
                  selected: mode == GameMode.hideAndSeek,
                  onTap: enabled
                      ? () => onModeChanged(GameMode.hideAndSeek)
                      : null,
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: _ModeCard(
                  title: 'Infected',
                  subtitle: 'Caught hiders join seekers',
                  icon: Icons.coronavirus_outlined,
                  selected: mode == GameMode.infected,
                  onTap: enabled
                      ? () => onModeChanged(GameMode.infected)
                      : null,
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 20),
        const SectionHeader('Timing', icon: Icons.timer_outlined),
        AppCard(
          child: Column(
            children: [
              _SettingSlider(
                controller: matchDurationController,
                label: 'Match duration',
                min: GameConfig.minMatchSeconds,
                max: GameConfig.maxMatchSeconds,
                step: 60,
                format: formatSeconds,
                enabled: enabled,
              ),
              _SettingSlider(
                controller: hidingDurationController,
                label: 'Hiding time',
                min: GameConfig.minHidingSeconds,
                max: GameConfig.maxHidingSeconds,
                step: 10,
                format: formatSeconds,
                enabled: enabled,
              ),
            ],
          ),
        ),
        const SizedBox(height: 20),
        const SectionHeader('Catch radius', icon: Icons.radar),
        AppCard(
          child: _SettingSlider(
            controller: catchRadiusController,
            label: 'Seeker must be within',
            min: GameConfig.minCatchRadiusMeters,
            max: GameConfig.maxCatchRadiusMeters,
            step: 1,
            format: (v) => '${v % 1 == 0 ? v.toInt() : v} m',
            enabled: enabled,
          ),
        ),
        const SizedBox(height: 20),
        const SectionHeader('Reveal windows', icon: Icons.visibility_outlined),
        AppCard(
          child: Column(
            children: [
              _SettingSlider(
                controller: revealIntervalController,
                label: 'Hiders revealed every',
                min: GameConfig.minRevealIntervalSeconds,
                max: GameConfig.maxRevealIntervalSeconds,
                step: 30,
                format: formatSeconds,
                enabled: enabled,
              ),
              _SettingSlider(
                controller: revealDurationController,
                label: 'Each reveal lasts',
                min: GameConfig.minRevealDurationSeconds,
                max: GameConfig.maxRevealDurationSeconds,
                step: 5,
                format: formatSeconds,
                enabled: enabled,
                // Shown inline, re-checked whenever either value changes.
                also: revealIntervalController,
                error: (v) =>
                    v >= (num.tryParse(revealIntervalController.text) ?? 0)
                    ? 'Must be shorter than the reveal interval.'
                    : null,
              ),
            ],
          ),
        ),
      ],
    );
  }
}

/// One of the two selectable mode cards. The border/background animate
/// between the selected and unselected look instead of snapping.
class _ModeCard extends StatelessWidget {
  const _ModeCard({
    required this.title,
    required this.subtitle,
    required this.icon,
    required this.selected,
    required this.onTap,
  });

  final String title;
  final String subtitle;
  final IconData icon;
  final bool selected;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final color = selected ? NexusTheme.accent : NexusTheme.dimText;
    // InkWell + Semantics: reachable by screen readers and keyboards.
    return Semantics(
      button: true,
      selected: selected,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(NexusTheme.cardRadius),
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 250),
          curve: Curves.easeInOut,
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(
            color: selected
                ? NexusTheme.accent.withValues(alpha: 0.12)
                : NexusTheme.surface,
            borderRadius: BorderRadius.circular(NexusTheme.cardRadius),
            border: Border.all(
              color: selected ? NexusTheme.accent : NexusTheme.hairline,
              width: selected ? 1.5 : 1,
            ),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Icon(icon, color: color),
              const SizedBox(height: 8),
              Text(
                title,
                style: Theme.of(context).textTheme.titleSmall?.copyWith(
                  color: selected ? NexusTheme.accent : NexusTheme.textPrimary,
                ),
              ),
              const SizedBox(height: 2),
              Text(
                subtitle,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: Theme.of(context).textTheme.bodySmall,
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// "45s", "20 min", "2 min 30s", "1 h 30 min".
String formatSeconds(num value) {
  final s = value.round();
  if (s < 60) {
    return '${s}s';
  }
  final h = s ~/ 3600;
  final m = (s % 3600) ~/ 60;
  final rest = s % 60;
  return [
    if (h > 0) '$h h',
    if (m > 0) '$m min',
    if (rest > 0) '${rest}s',
  ].join(' ');
}

/// Slider bound to a text controller (the controller keeps the raw number
/// the callers already parse), with the formatted value beside the label.
class _SettingSlider extends StatelessWidget {
  const _SettingSlider({
    required this.controller,
    required this.label,
    required this.min,
    required this.max,
    required this.step,
    required this.format,
    required this.enabled,
    this.also,
    this.error,
  });

  final TextEditingController controller;
  final String label;
  final num min;
  final num max;
  final num step;
  final String Function(num value) format;
  final bool enabled;
  final Listenable? also;
  final String? Function(num value)? error;

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: Listenable.merge([controller, also]),
      builder: (context, _) {
        final value = (num.tryParse(controller.text) ?? min).clamp(min, max);
        final errorText = error?.call(value);
        final theme = Theme.of(context).textTheme;
        return Padding(
          padding: const EdgeInsets.only(top: 4),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Expanded(child: Text(label, style: theme.bodyMedium)),
                  Text(
                    format(value),
                    style: theme.titleSmall?.copyWith(color: NexusTheme.accent),
                  ),
                ],
              ),
              Slider(
                value: value.toDouble(),
                min: min.toDouble(),
                max: max.toDouble(),
                divisions: ((max - min) / step).round(),
                label: format(value),
                onChanged: enabled
                    ? (v) {
                        // Snap to the step grid from min (10, 20, … not 15).
                        final snapped = min + ((v - min) / step).round() * step;
                        controller.text = '${snapped.round()}';
                      }
                    : null,
              ),
              if (errorText != null)
                Text(
                  errorText,
                  style: theme.bodySmall?.copyWith(color: NexusTheme.danger),
                ),
            ],
          ),
        );
      },
    );
  }
}
