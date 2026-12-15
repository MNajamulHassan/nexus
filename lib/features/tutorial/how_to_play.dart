import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../app/theme.dart';
import '../../core/audio/sound_service.dart';

/// One how-to-play card: a picture and one short sentence.
class TutorialStep {
  const TutorialStep(this.icon, this.text);

  final IconData icon;
  final String text;
}

/// Rules per mode, keyed like the server's game mode ('hide_and_seek',
/// 'infected') plus 'zombie' for solo practice.
const tutorials = <String, List<TutorialStep>>{
  'hide_and_seek': [
    TutorialStep(
      Icons.visibility_off_rounded,
      'One player is the seeker. Everyone else hides inside the play area.',
    ),
    TutorialStep(
      Icons.timer_rounded,
      'Hiders get a head start. The seeker waits until hiding time is up.',
    ),
    TutorialStep(
      Icons.radar_rounded,
      'Every few minutes the seeker sees where all hiders are, for a short time.',
    ),
    TutorialStep(
      Icons.back_hand_rounded,
      'The seeker gets close to a hider and taps Catch. Caught hiders are out.',
    ),
    TutorialStep(
      Icons.flag_rounded,
      'Hiders: in a task zone, stay 20 seconds or win a quick minigame (wires, colour sort). Your team shares the count.',
    ),
    TutorialStep(
      Icons.layers_rounded,
      'The seeker can see red zones. Green zones are for hiders only. You need at least one red.',
    ),
    TutorialStep(
      Icons.emoji_events_rounded,
      'Seeker wins by catching everyone. Hiders win by finishing the tasks or lasting until time runs out.',
    ),
  ],
  'infected': [
    TutorialStep(
      Icons.visibility_off_rounded,
      'One player starts as the seeker. Everyone else hides inside the play area.',
    ),
    TutorialStep(
      Icons.coronavirus_rounded,
      'Get caught and you turn into a seeker. The hunting team keeps growing.',
    ),
    TutorialStep(
      Icons.radar_rounded,
      'Every few minutes the seekers see where all hiders are, for a short time.',
    ),
    TutorialStep(
      Icons.flag_rounded,
      'Hiders: finish task zones together. Seekers see red zones; green ones are hiders only.',
    ),
    TutorialStep(
      Icons.emoji_events_rounded,
      'Seekers win by infecting everyone. Hiders win by finishing the tasks or lasting until time runs out.',
    ),
  ],
  'zombie': [
    TutorialStep(
      Icons.place_rounded,
      'Pick a spot on the map to walk to. That is your goal.',
    ),
    TutorialStep(
      Icons.directions_walk_rounded,
      'Zombies spawn around you and chase you once they notice you.',
    ),
    TutorialStep(
      Icons.emoji_events_rounded,
      'Reach your goal before a zombie reaches you.',
    ),
  ],
};

Color _modeColor(String key) => switch (key) {
  'infected' => NexusTheme.modeInfected,
  'zombie' => NexusTheme.modeZombie,
  _ => NexusTheme.modeHideSeek,
};

String _seenKey(String key) => 'tutorial_seen_$key';

/// Shows the cards for [modeKey] the first time this phone opens that mode.
Future<void> showHowToPlayOnce(BuildContext context, String modeKey) async {
  final prefs = await SharedPreferences.getInstance();
  if (prefs.getBool(_seenKey(modeKey)) ?? false) {
    return;
  }
  if (context.mounted) {
    await showHowToPlay(context, modeKey);
  }
}

/// Opens the how-to-play cards for [modeKey]: swipe or tap through, Skip at
/// any time. Marks the mode as seen.
Future<void> showHowToPlay(BuildContext context, String modeKey) async {
  final steps = tutorials[modeKey];
  if (steps == null) {
    return;
  }
  final prefs = await SharedPreferences.getInstance();
  await prefs.setBool(_seenKey(modeKey), true);
  if (!context.mounted) {
    return;
  }
  final reduceMotion = MediaQuery.of(context).disableAnimations;
  await showGeneralDialog<void>(
    context: context,
    barrierDismissible: true,
    barrierLabel: 'Close how to play',
    barrierColor: NexusTheme.textPrimary.withValues(alpha: 0.55),
    transitionDuration: Duration(milliseconds: reduceMotion ? 0 : 220),
    pageBuilder: (context, _, _) =>
        HowToPlayCards(steps: steps, color: _modeColor(modeKey)),
    transitionBuilder: (context, animation, _, child) {
      final curved = CurvedAnimation(parent: animation, curve: Curves.easeOut);
      return FadeTransition(
        opacity: curved,
        child: ScaleTransition(
          scale: Tween(begin: 0.94, end: 1.0).animate(curved),
          child: child,
        ),
      );
    },
  );
}

/// The paged cards themselves (public for tests).
class HowToPlayCards extends StatefulWidget {
  const HowToPlayCards({super.key, required this.steps, required this.color});

  final List<TutorialStep> steps;
  final Color color;

  @override
  State<HowToPlayCards> createState() => _HowToPlayCardsState();
}

class _HowToPlayCardsState extends State<HowToPlayCards> {
  final _pages = PageController();
  int _index = 0;

  @override
  void dispose() {
    _pages.dispose();
    super.dispose();
  }

  void _go(int to) => _pages.animateToPage(
    to,
    duration: MediaQuery.of(context).disableAnimations
        ? const Duration(milliseconds: 1)
        : const Duration(milliseconds: 260),
    curve: Curves.easeOut,
  );

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final last = _index == widget.steps.length - 1;
    // Grape takes white icons; the light mode colours take ink.
    final iconColor = widget.color == NexusTheme.modeHideSeek
        ? Colors.white
        : NexusTheme.textPrimary;
    return SafeArea(
      child: Center(
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 18),
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 420),
            child: Material(
              color: NexusTheme.background,
              borderRadius: BorderRadius.circular(32),
              child: Padding(
                padding: const EdgeInsets.fromLTRB(18, 12, 18, 18),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Row(
                      children: [
                        Expanded(
                          child: Text('HOW TO PLAY', style: text.titleLarge),
                        ),
                        TextButton(
                          onPressed: () => Navigator.pop(context),
                          child: const Text('Skip'),
                        ),
                      ],
                    ),
                    const SizedBox(height: 8),
                    SizedBox(
                      height: 340,
                      child: PageView.builder(
                        controller: _pages,
                        itemCount: widget.steps.length,
                        onPageChanged: (i) {
                          SoundService.instance.play(Sfx.cardFlip);
                          setState(() => _index = i);
                        },
                        itemBuilder: (context, i) => Column(
                          children: [
                            SizedBox(
                              height: 200,
                              width: double.infinity,
                              child: DecoratedBox(
                                decoration: BoxDecoration(
                                  color: widget.color,
                                  borderRadius: BorderRadius.circular(22),
                                  border: Border.all(
                                    color: NexusTheme.textPrimary,
                                    width: 2,
                                  ),
                                ),
                                child: Center(
                                  child: Icon(
                                    widget.steps[i].icon,
                                    size: 96,
                                    color: iconColor,
                                  ),
                                ),
                              ),
                            ),
                            const SizedBox(height: 16),
                            Text(
                              widget.steps[i].text,
                              textAlign: TextAlign.center,
                              style: text.titleMedium?.copyWith(
                                fontWeight: FontWeight.w800,
                                height: 1.3,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                    const SizedBox(height: 8),
                    Row(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        for (var i = 0; i < widget.steps.length; i++)
                          AnimatedContainer(
                            duration: const Duration(milliseconds: 160),
                            margin: const EdgeInsets.symmetric(horizontal: 4),
                            width: i == _index ? 26 : 10,
                            height: 10,
                            decoration: BoxDecoration(
                              color: i == _index
                                  ? widget.color
                                  : NexusTheme.hairline,
                              borderRadius: BorderRadius.circular(999),
                              border: Border.all(
                                color: NexusTheme.textPrimary,
                                width: i == _index ? 1.5 : 0,
                              ),
                            ),
                          ),
                      ],
                    ),
                    const SizedBox(height: 16),
                    Row(
                      children: [
                        OutlinedButton(
                          // The theme's buttons are full width; this one sits beside Next.
                          style: OutlinedButton.styleFrom(
                            minimumSize: const Size(64, 56),
                          ),
                          onPressed: _index == 0 ? null : () => _go(_index - 1),
                          child: const Icon(
                            Icons.arrow_back_rounded,
                            semanticLabel: 'Back',
                          ),
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: FilledButton(
                            onPressed: last
                                ? () => Navigator.pop(context)
                                : () => _go(_index + 1),
                            child: Text(last ? 'Got it' : 'Next'),
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
