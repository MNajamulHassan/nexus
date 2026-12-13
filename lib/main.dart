import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:mapbox_maps_flutter/mapbox_maps_flutter.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import 'app/app.dart';
import 'app/theme.dart';
import 'core/constants/env.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();

  MapboxOptions.setAccessToken(AppEnv.mapboxAccessToken);

  if (!AppEnv.hasSupabaseConfig) {
    // A screen instead of a pre-runApp throw (blank/crashed app).
    runApp(
      MaterialApp(
        theme: NexusTheme.light,
        home: const Scaffold(
          body: Center(
            child: Padding(
              padding: EdgeInsets.all(24),
              child: Text(
                'Missing Supabase config. Run with '
                '--dart-define-from-file=env/dev.json and set SUPABASE_URL '
                'and SUPABASE_PUBLISHABLE_KEY.',
                textAlign: TextAlign.center,
              ),
            ),
          ),
        ),
      ),
    );
    return;
  }

  await Supabase.initialize(
    url: AppEnv.supabaseUrl,
    publishableKey: AppEnv.supabasePublishableKey,
  );

  runApp(const ProviderScope(child: NexusApp()));
}
