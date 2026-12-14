import '../../models/game.dart';

/// A hider's most recent reveal-window position, kept after the window
/// closes so the seeker still has something to hunt toward.
class LastPing {
  const LastPing(this.sighting, this.seenAt);

  final HiderSighting sighting;

  /// Server-clock time this seeker last received the position. The server
  /// only returns fixes it received in the last 30s, so this is within ~30s
  /// of when the hider was actually there.
  final DateTime seenAt;

  int ageSeconds(DateTime now) => now.difference(seenAt).inSeconds;
}

/// Merges this tick's [fresh] sightings into [previous]. Drops pings for
/// anyone no longer in [activeHiderIds] (caught, disconnected, turned
/// seeker) and pings older than [maxAge].
Map<String, LastPing> updateLastPings(
  Map<String, LastPing> previous,
  List<HiderSighting> fresh,
  DateTime now,
  Set<String> activeHiderIds,
  Duration maxAge,
) {
  final next = <String, LastPing>{
    for (final entry in previous.entries)
      if (activeHiderIds.contains(entry.key) &&
          now.difference(entry.value.seenAt) <= maxAge)
        entry.key: entry.value,
  };
  for (final sighting in fresh) {
    if (activeHiderIds.contains(sighting.playerId)) {
      next[sighting.playerId] = LastPing(sighting, now);
    }
  }
  return next;
}
