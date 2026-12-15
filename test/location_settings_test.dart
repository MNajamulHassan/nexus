import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:geolocator/geolocator.dart';
import 'package:nexus/core/location/location_service.dart';

void main() {
  test(
    'Android match tracking uses a foreground service on a fixed interval',
    () {
      final settings = LocationService.matchLocationSettings(
        TargetPlatform.android,
      );
      expect(settings, isA<AndroidSettings>());
      final android = settings as AndroidSettings;
      expect(android.distanceFilter, 0);
      expect(android.intervalDuration, const Duration(seconds: 3));
      expect(android.foregroundNotificationConfig, isNotNull);
      expect(android.accuracy, LocationAccuracy.high);
      expect(android.forceLocationManager, isFalse);
    },
  );

  test(
    'after Google Location Accuracy is declined, tracking uses plain GPS',
    () {
      final settings = LocationService.matchLocationSettings(
        TargetPlatform.android,
        gpsOnly: true,
      ) as AndroidSettings;
      expect(settings.forceLocationManager, isTrue);
    },
  );

  test('other platforms fall back to plain high-accuracy settings', () {
    final settings = LocationService.matchLocationSettings(TargetPlatform.iOS);
    expect(settings, isNot(isA<AndroidSettings>()));
    expect(settings.distanceFilter, 0);
  });
}
