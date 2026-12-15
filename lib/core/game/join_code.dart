abstract final class JoinCode {
  static final _allowed = RegExp(r'^[A-Z0-9]{6}$');

  /// Trim, drop internal whitespace, then uppercase.
  static String normalize(String raw) {
    return raw.replaceAll(RegExp(r'\s+'), '').toUpperCase();
  }

  static String? validate(String raw) {
    final code = normalize(raw);
    if (code.isEmpty) {
      return 'Enter a 6-character join code.';
    }
    if (!_allowed.hasMatch(code)) {
      return 'Join codes are 6 letters or numbers.';
    }
    return null;
  }
}

/// QR payload for a lobby. Prefixed so a random QR code (a URL, a Wi-Fi
/// code) is never mistaken for a join code.
abstract final class JoinQr {
  static const prefix = 'manhunt:join:';

  static String encode(String joinCode) =>
      '$prefix${JoinCode.normalize(joinCode)}';

  /// Returns the normalized join code, or null if [raw] is not a Manhunt
  /// lobby QR.
  static String? decode(String? raw) {
    if (raw == null) {
      return null;
    }
    final trimmed = raw.trim();
    if (!trimmed.toLowerCase().startsWith(prefix)) {
      return null;
    }
    final code = JoinCode.normalize(trimmed.substring(prefix.length));
    return JoinCode.validate(code) == null ? code : null;
  }
}
