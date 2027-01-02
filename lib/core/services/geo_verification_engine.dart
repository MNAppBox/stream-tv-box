import 'dart:async';

import 'vpn_network.dart';

/// Two fixed HTTPS providers, one group and one deadline. No native tunnel
/// commands or country cache. The first valid country (including non-DE)
/// wins; failed providers cannot hide stronger evidence from one another.
class GeoVerificationEngine {
  static const hedge = Duration(milliseconds: 600);
  static const deadline = Duration(milliseconds: 4500);

  static GeoVerificationFailure classify(Object error) {
    if (error is GeoVerificationFailure) return error;
    if (error is FormatException) {
      return const GeoVerificationFailure('ungültige Antwort', kind: 4);
    }
    final detail = error is VpnFailure
        ? error.detail
        : error is TimeoutException
        ? 'Zeitüberschreitung'
        : 'ungültige Antwort';
    if (detail == 'Tunnel getrennt' ||
        detail == 'Geo-Prüfung abgebrochen' ||
        detail == 'Verbindungsmodus geändert') {
      return GeoVerificationFailure(detail, kind: 5);
    }
    if (detail == 'TLS-Fehler') {
      return GeoVerificationFailure(detail, kind: 4);
    }
    if (detail == GeoRecheck.localBusyDetail) {
      return GeoVerificationFailure(detail, kind: 3);
    }
    if (const {
          'DNS',
          'DNS oder Netzwerk',
          'Zeitüberschreitung',
          'HTTP 408',
          'HTTP 429',
        }.contains(detail) ||
        RegExp(r'^HTTP 5[0-9]{2}$').hasMatch(detail)) {
      return GeoVerificationFailure(detail, kind: 2, transient: true);
    }
    return GeoVerificationFailure(detail, kind: 4);
  }

  static Future<String> verify({
    required Future<String> Function(Uri) request,
    required bool preferBackup,
    required bool parallel,
    required bool Function() current,
    required VpnRequestScope scope,
    required void Function(String) onProvider,
    Duration timeout = deadline,
    Duration stagger = hedge,
  }) async {
    scope.guard();
    final result = Completer<String>();
    final watch = Stopwatch()..start();
    final endpoints = preferBackup
        ? [VpnNetwork.backup, VpnNetwork.location]
        : [VpnNetwork.location, VpnNetwork.backup];
    GeoVerificationFailure? strongest;
    var launched = 0, failed = 0;
    Timer? delayed, limit;
    void abort() {
      if (!result.isCompleted) {
        result.completeError(
          const GeoVerificationFailure('Verbindungsmodus geändert', kind: 5),
        );
      }
    }

    void fail(GeoVerificationFailure fault) {
      if (strongest == null || fault.kind > strongest!.kind) strongest = fault;
    }

    void expire() {
      if (result.isCompleted) return;
      if (!current()) {
        abort();
        return;
      }
      fail(
        const GeoVerificationFailure(
          'Zeitüberschreitung',
          kind: 2,
          transient: true,
        ),
      );
      result.completeError(strongest!);
    }

    Future<void> start() async {
      if (result.isCompleted || launched >= 2) return;
      if (!current()) {
        abort();
        return;
      }
      if (watch.elapsed >= timeout) {
        expire();
        return;
      }
      final uri = endpoints[launched++];
      try {
        final body = await request(uri);
        if (result.isCompleted) return;
        if (!current()) {
          abort();
          return;
        }
        if (watch.elapsed >= timeout) {
          expire();
          return;
        }
        final code = VpnNetwork.country(body);
        onProvider(uri == VpnNetwork.backup ? 'Country.is' : 'IPinfo');
        result.complete(code);
      } catch (error) {
        if (result.isCompleted) return;
        if (!current()) {
          abort();
          return;
        }
        // A late exception must not replace the deadline outcome merely
        // because its microtask ran before the timer callback.
        if (watch.elapsed >= timeout) {
          expire();
          return;
        }
        final fault = classify(error);
        fail(fault);
        failed++;
        // Route/cancellation evidence is terminal; never accept a reply
        // from the competing probe after the owner has been invalidated.
        if (fault.kind == 5 || failed == 2) {
          result.completeError(strongest!);
        } else if (launched == 1) {
          delayed?.cancel();
          delayed = Timer(Duration.zero, start);
        }
      }
    }

    scope.attach(abort);
    try {
      limit = Timer(timeout, expire);
      delayed = Timer(parallel ? Duration.zero : stagger, start);
      unawaited(start());
      return await result.future;
    } finally {
      limit?.cancel();
      delayed?.cancel();
      scope.detach(abort);
    }
  }
}

