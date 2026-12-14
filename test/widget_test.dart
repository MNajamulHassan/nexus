import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nexus/app/app.dart';
import 'package:nexus/core/auth/auth_models.dart';
import 'package:nexus/core/auth/identity_providers.dart';

class _ReadyIdentityController extends PlayerIdentityController {
  @override
  Future<PlayerIdentity> build() async {
    return PlayerIdentity(
      userId: 'test-user',
      profile: PlayerProfile(
        id: 'test-user',
        displayName: 'Tester',
        createdAt: DateTime.utc(2026, 1, 1),
      ),
    );
  }
}

void main() {
  testWidgets('Home screen shows title and game actions', (tester) async {
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          playerIdentityProvider.overrideWith(_ReadyIdentityController.new),
        ],
        child: const NexusApp(),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('MANHUNT'), findsOneWidget);
    expect(find.text('Start a game'), findsOneWidget);
    expect(find.text('HIDE & SEEK'), findsOneWidget);
    expect(find.bySemanticsLabel('Zombie Mode (Solo)'), findsOneWidget);

    // Join Game and the name row sit below the mode tiles.
    await tester.scrollUntilVisible(
      find.text('Edit Name'),
      100,
      scrollable: find.byType(Scrollable).first,
    );
    expect(find.textContaining('Tester', findRichText: true), findsOneWidget);
    expect(find.text('Join Game'), findsOneWidget);
    await tester.drag(find.byType(Scrollable).first, const Offset(0, 2000));
    await tester.pumpAndSettle();

    await tester.tap(find.byTooltip('Debug tools'));
    await tester.pumpAndSettle();

    expect(find.text('GPS Test'), findsOneWidget);
    expect(find.text('Map Test'), findsOneWidget);
    expect(find.text('Map Editor'), findsOneWidget);
  });
}
