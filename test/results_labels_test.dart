import 'package:flutter_test/flutter_test.dart';
import 'package:nexus/features/results/results_screen.dart';

void main() {
  String label(String? reason, int seconds, {bool disconnected = false}) =>
      uncaughtHiderLabel(
        reason: reason,
        disconnected: disconnected,
        seconds: seconds,
      );

  test('only a timed-out match counts as surviving the whole match', () {
    expect(label('timeout', 300), 'Survived the whole match');
    expect(label('host_ended', 130), 'Not caught · host ended it at 2m 10s');
    expect(label('host_ended', 0), 'Not caught · ended before the hunt');
    expect(label('tasks_done', 95), 'Not caught in 1m 35s');
    expect(label('timeout', 300, disconnected: true), 'Disconnected');
  });
}
