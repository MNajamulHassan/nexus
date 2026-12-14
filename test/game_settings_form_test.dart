import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nexus/app/theme.dart';
import 'package:nexus/features/game_create/game_settings_form.dart';

void main() {
  testWidgets('settings form fits 360 wide and has no mode picker', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(360, 640);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    final matchDuration = TextEditingController(text: '1200');
    final hidingDuration = TextEditingController(text: '180');
    final catchRadius = TextEditingController(text: '20');
    final revealInterval = TextEditingController(text: '600');
    final revealDuration = TextEditingController(text: '30');
    addTearDown(() {
      matchDuration.dispose();
      hidingDuration.dispose();
      catchRadius.dispose();
      revealInterval.dispose();
      revealDuration.dispose();
    });

    await tester.pumpWidget(
      MaterialApp(
        theme: NexusTheme.light,
        home: Scaffold(
          body: SingleChildScrollView(
            child: GameSettingsForm(
              matchDurationController: matchDuration,
              hidingDurationController: hidingDuration,
              catchRadiusController: catchRadius,
              revealIntervalController: revealInterval,
              revealDurationController: revealDuration,
            ),
          ),
        ),
      ),
    );
    await tester.pump();

    expect(tester.takeException(), isNull);
    // The mode is picked once, on Home; the form must not ask again.
    expect(find.text('Hide & Seek'), findsNothing);
    expect(find.text('Infected'), findsNothing);
  });
}
