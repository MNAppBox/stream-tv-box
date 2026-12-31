/// Short-lived playback hints. Never persisted or shared between routes.
class SessionHints {
  final _clock = Stopwatch()..start();
  final _urls = <String, int>{};
  (int, int)? _route;
  int _expires = 0;
  Object? _pending;

  void reset() {
    _urls.clear();
    _pending = null;
    _expires = 0;
    _route = null;
  }

  void bind(int tunnel, int epoch) {
    if (_route != (tunnel, epoch)) {
      reset();
      _route = (tunnel, epoch);
    }
  }

  void rejected(Object selection) => _pending = selection;

  void playing(Object selection, String url) {
    if (!identical(selection, _pending)) return;
    _pending = null;
    if (_route == null || url.length > 4096) return;
    _urls.remove(url);
    if (_urls.length >= 32) _urls.remove(_urls.keys.first);
    _urls[url] = _clock.elapsedMilliseconds + 300000;
  }

  bool prefer(String url) => (_urls[url] ?? 0) > _clock.elapsedMilliseconds;

  void sample(int segments, double rate, double buffer, bool healthy) {
    if (!healthy || !rate.isFinite || rate < 4) {
      _expires = 0;
    } else if (segments >= 2 && buffer >= 4 && rate >= 6) {
      _expires = _clock.elapsedMilliseconds + 20000;
    }
  }

  int seed(int normal) =>
      normal == 900000 && _expires > _clock.elapsedMilliseconds
      ? 1800000
      : normal;
}

