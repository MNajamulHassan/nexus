import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nexus/app/theme.dart';
import 'package:nexus/features/tutorial/how_to_play.dart';

void main() {
  testWidgets('cards page through and close on Got it', (tester) async {
    // Phone-sized, with the app theme: its full-width buttons once broke
    // the Back/Next row.
    tester.view.physicalSize = const Size(1080, 2400);
    tester.view.devicePixelRatio = 2.625;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(
        theme: NexusTheme.light,
        home: Builder(
          builder: (context) => TextButton(
            onPressed: () => showDialog<void>(
              context: context,
              builder: (_) => const HowToPlayCards(
                steps: [
                  TutorialStep(Icons.flag_rounded, 'First rule'),
                  TutorialStep(Icons.radar_rounded, 'Second rule'),
                ],
                color: NexusTheme.modeHideSeek,
              ),
            ),
            child: const Text('open'),
          ),
        ),
      ),
    );
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    expect(find.text('First rule'), findsOneWidget);
    expect(find.text('Next'), findsOneWidget);

    await tester.tap(find.text('Next'));
    await tester.pumpAndSettle();
    expect(find.text('Second rule'), findsOneWidget);
    expect(find.text('Got it'), findsOneWidget);

    await tester.tap(find.text('Got it'));
    await tester.pumpAndSettle();
    expect(find.text('Second rule'), findsNothing);
  });

  test('every mode has rules', () {
    for (final key in ['hide_and_seek', 'infected', 'zombie']) {
      expect(tutorials[key], isNotEmpty, reason: key);
    }
  });
}
