import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../app/theme.dart';
import '../../core/audio/sound_service.dart';
import '../../core/auth/identity_providers.dart';
import '../../core/game/game_providers.dart';
import '../../core/widgets/app_card.dart';
import '../../models/game.dart';

final _openGameProvider = FutureProvider.autoDispose<GameRecord?>(
  (ref) => ref.watch(gameRepositoryProvider).fetchMyOpenGame(),
);

class HomeScreen extends ConsumerWidget {
  const HomeScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final identity = ref.watch(playerIdentityProvider).value;
    final displayName = identity?.profile.displayName;
    final openGame = ref.watch(_openGameProvider).value;
    final text = Theme.of(context).textTheme;

    ref.listen<String?>(homeNoticeProvider, (previous, next) {
      if (next == null) {
        return;
      }
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(next)));
      ref.read(homeNoticeProvider.notifier).clear();
    });

    return Scaffold(
      body: SafeArea(
        child: ListView(
          padding: NexusTheme.pagePadding,
          children: [
            Row(
              children: [
                const _LogoMark(),
                const SizedBox(width: 12),
                Expanded(
                  child: Text(NexusTheme.appName, style: text.headlineSmall),
                ),
                ValueListenableBuilder<bool>(
                  valueListenable: SoundService.instance.enabled,
                  builder: (context, on, _) => IconButton(
                    tooltip: on ? 'Sound on' : 'Sound off',
                    isSelected: on,
                    icon: const Icon(Icons.volume_off_outlined),
                    selectedIcon: const Icon(Icons.volume_up_outlined),
                    onPressed: () => SoundService.instance.setEnabled(!on),
                  ),
                ),
                // Debug-only shortcuts to screens with no real entry point
                // of their own — never shown in a release build.
                if (kDebugMode)
                  PopupMenuButton<String>(
                    tooltip: 'Debug tools',
                    icon: const Icon(Icons.more_vert),
                    onSelected: (route) => context.push(route),
                    itemBuilder: (context) => const [
                      PopupMenuItem(
                        value: '/gps-test',
                        child: Text('GPS Test'),
                      ),
                      PopupMenuItem(
                        value: '/map-test',
                        child: Text('Map Test'),
                      ),
                      PopupMenuItem(
                        value: '/map-editor',
                        child: Text('Map Editor'),
                      ),
                    ],
                  ),
              ],
            ),
            const SizedBox(height: 4),
            Text(
              'Real places. Real hide and seek.',
              style: text.bodyMedium?.copyWith(color: NexusTheme.dimText),
            ),
            const SizedBox(height: 20),
            if (openGame != null) ...[
              AppCard(
                child: Row(
                  children: [
                    const Icon(
                      Icons.play_circle_outline,
                      color: NexusTheme.accent,
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Text(
                        openGame.status == 'LOBBY'
                            ? 'You are still in lobby ${openGame.joinCode}.'
                            : 'Your match is still running.',
                      ),
                    ),
                    TextButton(
                      onPressed: () => context.go(
                        openGame.status == 'LOBBY'
                            ? '/lobby/${openGame.id}'
                            : '/match/${openGame.id}',
                      ),
                      child: const Text('Return'),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 16),
            ],
            Text('Start a game', style: text.titleLarge),
            const SizedBox(height: 12),
            GridView.count(
              crossAxisCount: 2,
              shrinkWrap: true,
              physics: const NeverScrollableScrollPhysics(),
              mainAxisSpacing: 14,
              crossAxisSpacing: 14,
              childAspectRatio: 0.82,
              children: [
                _ModeTile(
                  title: 'Hide & Seek',
                  caption: 'Catch every hider',
                  icon: Icons.visibility_off_outlined,
                  color: NexusTheme.modeHideSeek,
                  ink: Colors.white,
                  onTap: () => context.push('/create-game'),
                ),
                _ModeTile(
                  title: 'Infected',
                  caption: 'Caught hiders hunt too',
                  icon: Icons.coronavirus_outlined,
                  color: NexusTheme.modeInfected,
                  onTap: () => context.push('/create-game?mode=infected'),
                ),
                _ModeTile(
                  title: 'Zombie',
                  caption: 'Solo practice',
                  semanticsLabel: 'Zombie Mode (Solo)',
                  icon: Icons.directions_walk,
                  color: NexusTheme.modeZombie,
                  onTap: () => context.push('/zombie-mode'),
                ),
              ],
            ),
            const SizedBox(height: 20),
            OutlinedButton.icon(
              onPressed: () => context.push('/join-game'),
              icon: const Icon(Icons.key_outlined),
              label: const Text('Join Game'),
            ),
            const SizedBox(height: 12),
            if (displayName != null)
              Row(
                children: [
                  Expanded(
                    child: Text.rich(
                      TextSpan(
                        text: 'Playing as ',
                        style: text.bodyMedium?.copyWith(
                          color: NexusTheme.dimText,
                        ),
                        children: [
                          TextSpan(
                            text: displayName,
                            style: text.titleSmall?.copyWith(
                              fontWeight: FontWeight.w800,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                  TextButton.icon(
                    onPressed: () => context.push('/choose-name'),
                    icon: const Icon(Icons.edit_outlined, size: 18),
                    label: const Text('Edit Name'),
                  ),
                ],
              ),
          ],
        ),
      ),
    );
  }
}

/// The MANHUNT logo (radar pin C+).
class _LogoMark extends StatelessWidget {
  const _LogoMark();

  @override
  Widget build(BuildContext context) {
    // Rendered from assets/brand/logo_c_plus.svg.
    return Image.asset(
      'assets/brand/logo.png',
      width: 52,
      height: 52,
      semanticLabel: 'MANHUNT logo',
    );
  }
}

/// A mode card in Oddball's tile style: one colour per mode, a line-art
/// icon on top, the name under an ink rule.
class _ModeTile extends StatelessWidget {
  const _ModeTile({
    required this.title,
    required this.caption,
    required this.icon,
    required this.color,
    required this.onTap,
    this.ink = NexusTheme.textPrimary,
    this.semanticsLabel,
  });

  final String title;
  final String caption;
  final IconData icon;
  final Color color;
  final Color ink;
  final VoidCallback onTap;
  final String? semanticsLabel;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    const radius = BorderRadius.all(Radius.circular(NexusTheme.cardRadius));
    return Semantics(
      button: true,
      label: semanticsLabel ?? title,
      excludeSemantics: true,
      child: Material(
        color: color,
        shape: const RoundedRectangleBorder(
          borderRadius: radius,
          side: BorderSide(color: NexusTheme.textPrimary, width: 2.5),
        ),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: () {
            SoundService.instance.play(Sfx.select);
            onTap();
          },
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Expanded(child: Icon(icon, size: 64, color: ink)),
              const Divider(
                height: 2.5,
                thickness: 2.5,
                color: NexusTheme.textPrimary,
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 12, 12, 14),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      title.toUpperCase(),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: text.titleMedium?.copyWith(color: ink),
                    ),
                    Text(
                      caption,
                      style: text.bodySmall?.copyWith(
                        color: ink,
                        fontWeight: FontWeight.w600,
                      ),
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
