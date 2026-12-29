/// A short manual-retry pause after an explicit HTTP refusal. Does not
/// switch routes, change URLs, alter the provider's policy or create requests.
class RequestGuard {
  String? _source;
  int? _tunnel;
  int _when = 0, _delay = 0;
  bool _notified = false;

  static int? status(String message) {
    final match = RegExp(
      r'\b(?:http(?:/\d+(?:\.\d+)?)?(?: error| status)?(?: code)?[: /]+|server returned )(204|[45]\d\d)\b',
      caseSensitive: false,
    ).firstMatch(message);
    if (match != null) return int.tryParse(match[1]!);
    final reason = RegExp(
      r'\b(401) unauthorized\b|\b(403) forbidden\b|'
      r'\b(404) not found\b|\b(410) gone\b|'
      r'\b(429) too many requests\b|\b(5\d\d) (?:server error|bad gateway|service unavailable|gateway timeout)\b',
      caseSensitive: false,
    ).firstMatch(message);
    if (reason == null) return null;
    return int.tryParse(
      reason.groups([1, 2, 3, 4, 5, 6]).whereType<String>().first,
    );
  }

  static int delayFor(String message) => switch (status(message)) {
    429 => 60000,
    204 || 401 || 403 || 404 || 410 || 441 => 10000,
    _ => 0,
  };

  static String description(String message) {
    if (const {
      'VPN-Vergleichszeit abgelaufen',
      'TCP-Verbindung ohne Antwort',
      'TLS-Verbindungsaufbau ohne Antwort',
      'TLS-Verbindungsaufbau fehlgeschlagen',
    }.contains(message)) {
      return '$message · OK zum Wiederholen';
    }
    return switch (status(message)) {
      401 || 403 => 'Zugriff vom Anbieter abgelehnt · OK nach 10 s',
      204 => 'Leere Senderantwort · OK nach 10 s',
      404 || 410 => 'Senderquelle nicht verfügbar · OK nach 10 s',
      429 => 'Zu viele Anfragen · Bitte eine Minute warten',
      441 => 'Anbieterfehler (HTTP 441) · OK nach 10 s',
      _ => 'Sender nicht verfügbar · OK zum Wiederholen',
    };
  }

  void remember(String source, int tunnel, int now, String problem) {
    final delay = delayFor(problem);
    if (delay == 0 || source.isEmpty || now < 0) return;
    _source = source;
    _tunnel = tunnel;
    _when = now;
    _delay = delay;
    _notified = false;
  }

  int remaining(String source, int tunnel, int now) {
    if (_source != source || _tunnel != tunnel || now < _when) return 0;
    final left = _delay - (now - _when);
    return left > 0 ? left : 0;
  }

  /// Rate-limit the notice and diagnostic line even when OK is held down.
  bool takeNotice() {
    if (_notified) return false;
    _notified = true;
    return true;
  }
}
