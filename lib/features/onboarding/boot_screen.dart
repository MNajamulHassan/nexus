import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../app/theme.dart';
import '../../core/auth/auth_models.dart';
import '../../core/auth/identity_providers.dart';
import '../../core/widgets/app_error_state.dart';
import '../../core/widgets/radar_loader.dart';

class BootScreen extends ConsumerWidget {
  const BootScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final identity = ref.watch(playerIdentityProvider);

    return Scaffold(
      body: SafeArea(
        child: Center(
          child: identity.when(
            data: (_) => const BootBrand(),
            loading: () => const BootBrand(),
            error: (error, _) => AppErrorState(
              icon:
                  error is IdentityException &&
                      error.kind == IdentityErrorKind.network
                  ? Icons.wifi_off
                  : Icons.error_outline,
              message: error is IdentityException
                  ? error.message
                  : 'Could not start Manhunt. $error',
              onRetry: () {
                ref.read(playerIdentityProvider.notifier).retry();
              },
            ),
          ),
        ),
      ),
    );
  }
}

/// The animated logo and name shown while the app starts. main() shows it
/// too, before the app is ready, so the two look like one screen.
class BootBrand extends StatelessWidget {
  const BootBrand({super.key});

  @override
  Widget build(BuildContext context) {
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        const RadarLoader(size: 140),
        const SizedBox(height: 24),
        Text(
          NexusTheme.appName,
          style: Theme.of(context).textTheme.displaySmall
              ?.copyWith(color: NexusTheme.accent),
        ),
      ],
    );
  }
}
