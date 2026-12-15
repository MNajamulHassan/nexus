import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nexus/app/theme.dart';
import 'package:nexus/features/tasks/task_minigames.dart';

Widget _host(Widget child) => MaterialApp(
  theme: NexusTheme.light,
  home: Scaffold(
    body: Center(child: SizedBox(width: 360, child: child)),
  ),
);

void main() {
  testWidgets('sort game is solved by tapping matching bins', (tester) async {
    var solved = false;
    final queue = () {
      final r = math.Random(7);
      return List.generate(8, (_) => r.nextInt(3));
    }();
    await tester.pumpWidget(
      _host(SortGame(onSolved: () => solved = true, random: math.Random(7))),
    );
    // A wrong bin is rejected without progress.
    await tester.tap(find.byKey(ValueKey('sort-bin-${(queue[0] + 1) % 3}')));
    await tester.pump();
    expect(find.text('0 of 8 sorted'), findsOneWidget);
    for (final bin in queue) {
      await tester.tap(find.byKey(ValueKey('sort-bin-$bin')));
      await tester.pump();
    }
    expect(solved, isTrue);
  });

  testWidgets('wires game is solved by dragging each wire', (tester) async {
    var solved = false;
    final right = List.generate(4, (i) => i)..shuffle(math.Random(3));
    await tester.pumpWidget(
      _host(WiresGame(onSolved: () => solved = true, random: math.Random(3))),
    );
    final box = tester.getTopLeft(find.byType(CustomPaint).last);
    Offset node(double x, int row) => box + Offset(x, (row + 0.5) * 70);
    for (var wire = 0; wire < 4; wire++) {
      final to = right.indexOf(wire);
      await tester.dragFrom(node(28, wire), node(332, to) - node(28, wire));
      await tester.pump();
    }
    expect(solved, isTrue);
  });
}
