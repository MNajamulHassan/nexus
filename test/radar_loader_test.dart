import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nexus/core/widgets/radar_loader.dart';

Widget _host({bool still = false}) => MaterialApp(
  home: MediaQuery(
    data: MediaQueryData(disableAnimations: still),
    child: const Scaffold(
      body: Center(child: RepaintBoundary(child: RadarLoader(size: 160))),
    ),
  ),
);

void main() {
  testWidgets('sweeps while loading', (tester) async {
    await tester.pumpWidget(_host());
    await tester.pump(const Duration(milliseconds: 600));
    expect(tester.hasRunningAnimations, isTrue);
    await expectLater(
      find.byType(RepaintBoundary).last,
      matchesGoldenFile('goldens/radar_loader_sweep.png'),
    );
  });

  testWidgets('shows the static logo with reduced motion', (tester) async {
    await tester.pumpWidget(_host(still: true));
    expect(tester.hasRunningAnimations, isFalse);
    await expectLater(
      find.byType(RepaintBoundary).last,
      matchesGoldenFile('goldens/radar_loader_still.png'),
    );
  });
}
