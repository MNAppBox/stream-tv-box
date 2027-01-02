import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

class VpnFailure implements Exception {
  const VpnFailure(this.detail, {this.transient = false});
  final String detail;
  final bool transient;
}

/// A typed group failure; unlike a generic VpnFailure, a permanent
/// verification fault may not be retried by the legacy transient heuristic.
class GeoVerificationFailure extends VpnFailure {
  const GeoVerificationFailure(super.detail, {required this.kind,
      super.transient});
  final int kind; // 2 transport, 3 local busy, 4 validation/TLS, 5 stale
}

/// A mode owns its control-plane requests. Cancellation closes their sockets
/// and prevents obsolete retries, without sharing connections across routes.
class VpnRequestScope {
  final _abort = <void Function()>{};
  bool _cancelled = false;

  void guard() {
    if (_cancelled) throw const VpnFailure('Verbindungsmodus geändert');
  }

  void attach(void Function() abort) {
    guard();
    _abort.add(abort);
  }

  void detach(void Function() abort) => _abort.remove(abort);

  void cancel() {
    if (_cancelled) return;
    _cancelled = true;
    final callbacks = _abort.toList();
    _abort.clear();
    for (final abort in callbacks) {
      // One failed cleanup must not prevent the remaining cancellations.
      try {
        abort();
      } catch (_) {}
    }
  }

  Future<void> wait(Duration delay) {
    guard();
    final result = Completer<void>();
    final timer = Timer(delay, () => result.complete());
    void abort() {
      timer.cancel();
      if (!result.isCompleted) {
        result.completeError(const VpnFailure('Verbindungsmodus geändert'));
      }
    }

    attach(abort);
    return result.future.whenComplete(() => detach(abort));
  }
}

class GeoRecheck {
  static const localBusyDetail = 'Geo-Prüfung belegt';

  static bool localBusy(Object error) =>
      error is VpnFailure &&
      (error.detail == localBusyDetail ||
          error.detail == 'L01 · $localBusyDetail');

  static bool temporary(Object error) => error is GeoVerificationFailure
      ? error.transient
      : error is TimeoutException ||
      error is FormatException ||
      error is VpnFailure &&
          (error.transient ||
              error.detail == 'HTTP 429' ||
              error.detail == 'keine Länderkennung' ||
              error.detail == 'ungültige Antwort');

  static Future<void> run(
    Future<void> Function() check, {
    required bool Function() stillCurrent,
    Duration delay = const Duration(milliseconds: 750),
    Duration? maxRetryElapsed,
    VpnRequestScope? scope,
    Duration busyDelay = const Duration(milliseconds: 350),
  }) async {
    final watch = Stopwatch()..start();
    void guard() {
      if (!stillCurrent()) throw const VpnFailure('Tunnel getrennt');
      scope?.guard();
    }

    Future<void> pause(Duration duration) async {
      if (scope == null) {
        await Future<void>.delayed(duration);
      } else {
        await scope.wait(duration);
      }
      guard();
    }

    var busyRetries = 0;
    var retried = false;
    guard();
    while (true) {
      try {
        await check();
        guard();
        return;
      } catch (error) {
        guard();
        // Saturation is local: keep this tunnel while cancelled probes drain.
        // Never start additional native workers or accept an unverified route.
        if (localBusy(error)) {
          final wait = busyDelay * (busyRetries + 1);
          if (retried ||
              busyRetries >= 2 ||
              watch.elapsed + wait > const Duration(milliseconds: 1600)) {
            rethrow;
          }
          busyRetries++;
          await pause(wait);
          continue;
        }
        // Keep the original transient retry limit. Do not stack a network
        // retry on top of a local-contention retry.
        if (retried ||
            busyRetries != 0 ||
            !temporary(error) ||
            (maxRetryElapsed != null && watch.elapsed >= maxRetryElapsed)) {
          rethrow;
        }
        retried = true;
        await pause(delay);
      }
    }
  }
}

class VpnNetwork {
  static final feed = Uri.https('www.vpngate.net', '/api/iphone/');
  static final location = Uri.https('ipinfo.io', '/json');

  // The native call limit is 3600 ms. Launch the hedge early enough to
  // give both calls that window inside the shared 4500 ms deadline.
  static const geoHedge = Duration(milliseconds: 600);
  static const geoDeadline = Duration(milliseconds: 4500);

  static final backup = Uri.https('api.country.is', '/');

  static Uri redirect(Uri current, String? target) {
    final next = target == null ? null : current.resolve(target);
    if (next == null ||
        next.scheme != 'https' ||
        next.userInfo.isNotEmpty ||
        next.port != 443 ||
        next.host != current.host) {
      throw const VpnFailure('unsichere Weiterleitung blockiert');
    }
    return next;
  }

  static String country(String body) {
    final data = jsonDecode(body);
    final code = data is Map ? data['country'] : null;
    if (code is! String || !RegExp(r'^[A-Z]{2}$').hasMatch(code)) {
      throw const VpnFailure('keine Länderkennung');
    }
    return code;
  }

  // The deadline covers both requests, including DNS and the stagger.
  static Future<String> locate({
    bool preferBackup = false,
    Future<String> Function(Uri)? boundRequest,
    void Function(String)? onProvider,
    VpnRequestScope? scope,
  }) async {
    final active = <HttpClient>[];
    try {
      return await firstCountry(
        () => boundRequest?.call(location) ??
            _once(location, active: active, scope: scope),
        delay: geoHedge,
        deadline: geoDeadline,
        fallback: () => boundRequest?.call(backup) ??
            _once(backup, active: active, scope: scope),
        onProvider: onProvider,
        preferBackup: preferBackup,
        scope: scope,
      );
    } finally {
      for (final client in active.toList()) {
        client.close(force: true);
      }
    }
  }

  static Future<String> firstCountry(
    Future<String> Function() request, {
    Future<String> Function()? fallback,
    bool preferBackup = false,
    void Function(String)? onProvider,
    Duration delay = const Duration(milliseconds: 600),
    Duration deadline = const Duration(milliseconds: 3800),
    VpnRequestScope? scope,
  }) async {
    scope?.guard();
    final result = Completer<String>();
    void abort() {
      if (!result.isCompleted) {
        result.completeError(const VpnFailure('Verbindungsmodus geändert'));
      }
    }

    scope?.attach(abort);
    Timer? timer;
    var launched = 0, failed = 0;
    Future<void> start() async {
      if (result.isCompleted || launched >= 2) return;
      final second = ++launched == 2;
      try {
        // Both providers remain eligible; the last verified winner simply
        // gets the head start. A valid non-DE answer still wins and fails
        // verification, rather than being ignored for a later DE answer.
        final useBackup = fallback != null && (second != preferBackup);
        final body = await (useBackup ? fallback : request)();
        if (result.isCompleted) return;
        // First valid country wins, even when it is outside Germany.
        final code = country(body);
        onProvider?.call(useBackup ? 'Country.is' : 'IPinfo');
        result.complete(code);
      } catch (e, trace) {
        if (result.isCompleted) return;
        failed++;
        if (failed == 2) {
          result.completeError(e, trace);
        } else if (launched == 1) {
          timer?.cancel();
          timer = Timer(Duration.zero, start);
        }
      }
    }

    timer = Timer(delay, start);
    final limit = Timer(deadline, () {
      if (!result.isCompleted) {
        result.completeError(
          const VpnFailure('Zeitüberschreitung', transient: true),
        );
      }
    });
    unawaited(start());
    try {
      return await result.future;
    } finally {
      limit.cancel();
      timer?.cancel();
      scope?.detach(abort);
    }
  }

  static Future<String> fetch(Uri uri, {
    VpnRequestScope? scope,
    bool discovery = false,
  }) async {
    final owner = scope ?? VpnRequestScope();
    for (var n = 0; ; n++) {
      owner.guard();
      try {
        final body = await _once(uri, scope: owner, discovery: discovery);
        owner.guard();
        return body;
      } on VpnFailure catch (e) {
        owner.guard();
        if (discovery || n != 0 || !e.transient) rethrow;
        await owner.wait(Duration(milliseconds: uri == location ? 350 : 2000));
      }
    }
  }

  static Future<String> _once(
    Uri uri, {
    List<HttpClient>? active,
    VpnRequestScope? scope,
    bool discovery = false,
  }) async {
    scope?.guard();
    final isFeed = uri == feed;
    final limit = isFeed
        ? 16 * 1024 * 1024
        : uri.host == 'www.vpnbook.com'
        ? 2097152
        : 32768;
    final client = HttpClient()
      ..connectionTimeout = const Duration(seconds: 10)
      ..userAgent = 'StreamBoxTV/1.2 (Android)';
    active?.add(client);
    void abort() => client.close(force: true);
    scope?.attach(abort);
    try {
      return await (() async {
        var url = uri;
        for (var i = 0; i <= 3; i++) {
          final req = await client.getUrl(url);
          req.followRedirects = false;
          req.headers.set('Cache-Control', 'no-cache');
          final res = await req.close();
          final status = res.statusCode;
          if ([301, 302, 303, 307, 308].contains(status)) {
            url = redirect(url, res.headers.value('location'));
            await res.drain<void>();
            continue;
          }
          if (status != 200) {
            throw VpnFailure(
              'HTTP $status',
              transient: status >= 500 || status == 408,
            );
          }
          final bytes = BytesBuilder(copy: false);
          await for (final chunk in res) {
            if (bytes.length + chunk.length > limit) {
              throw const VpnFailure('Antwort zu groß');
            }
            bytes.add(chunk);
          }
          // Non-UTF8 comments must not invalidate unrelated server rows.
          return utf8.decode(bytes.takeBytes(), allowMalformed: isFeed);
        }
        throw const VpnFailure('zu viele Weiterleitungen');
      })().timeout(
        Duration(
          seconds: discovery
              ? (isFeed ? 4 : 3)
              : isFeed
              ? 30
              : uri == location
              ? 5
              : 10,
        ),
      );
    } on TimeoutException {
      throw const VpnFailure('Zeitüberschreitung', transient: true);
    } on TlsException {
      throw const VpnFailure('TLS-Fehler');
    } on SocketException {
      throw const VpnFailure('DNS oder Netzwerk', transient: true);
    } on HttpException {
      throw const VpnFailure('HTTP-Verbindung abgebrochen', transient: true);
    } on FormatException {
      throw const VpnFailure('ungültige Antwort');
    } finally {
      active?.remove(client);
      scope?.detach(abort);
      client.close(force: true);
    }
  }
}

