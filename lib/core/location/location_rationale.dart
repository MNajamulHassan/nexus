import 'package:flutter/material.dart';
import 'package:geolocator/geolocator.dart';

import 'location_service.dart';

/// Explains why Manhunt needs location before the system prompt appears.
/// Only shown when the OS would actually ask (permission not decided yet).
Future<void> explainLocationIfNeeded(
  BuildContext context,
  LocationService service,
) async {
  if (await service.permissions.check() != LocationPermission.denied ||
      !context.mounted) {
    return;
  }
  await showDialog<void>(
    context: context,
    builder: (context) => AlertDialog(
      icon: const Icon(Icons.my_location),
      title: const Text('Location is the game'),
      content: const Text(
        'Manhunt uses your precise location to draw the play area, reveal '
        'hiders and check catches. It is only shared with your match while '
        'it runs, and deleted when the match ends.\n\n'
        'On the next screen, choose "While using the app" and keep '
        '"Precise" on.',
      ),
      actions: [
        FilledButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Continue'),
        ),
      ],
    ),
  );
}
