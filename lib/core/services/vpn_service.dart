import 'dart:async';

import 'package:shared_preferences/shared_preferences.dart';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:openvpn_flutter/openvpn_flutter.dart';

import 'de_provider.dart';
import 'live_health.dart';
import 'stream_speed.dart';
import 'vpn_network.dart';

class VpnService {
  static const playlistUrl = 'https://iptv-org.github.io/iptv/countries/de.m3u';
  static final instance = VpnService._();
  VpnService._();

  final _vpn = OpenVPN();
  final ready = ValueNotifier(false);
  final message = ValueNotifier('VPN wird vorbereitet …');
  bool _busy = false, _enabled = true, _initialized = false;
  Timer? _timer;
  String? _last;
  final _memory = RouteMemory();
  static const _memoryKey = 'de.speed.14';
  SharedPreferences? _prefs;
  int get _now => DateTime.now().millisecondsSinceEpoch;
  Future<void> _save() async {
    try {
      await _prefs?.setString(_memoryKey, _memory.encode());
    } catch (_) {}
  }

  int _tunnelId = 0;
  int get tunnelId => _tunnelId;
  bool reused = false;
  double? mbps;
  String get route =>
      '${_last ?? connectedVia} · ${mbps?.toStringAsFixed(1) ?? "–"} Mbit/s';
  bool canChange = false;
  double? get recentHls => _memory.live(_last ?? '', _now);

  void recordPlayback(double speed) {
    if (ready.value &&
        !_busy &&
        _last != null &&
        _memory.recordLive(_last!, speed, _now)) {
      unawaited(_save());
    }
  }

  Future<void> changeRoute() => _switch(recovery: false, stalled: false);

  Future<void> recoverPlayback({required bool stalled}) =>
      _switch(recovery: true, stalled: stalled);

  Future<void> _switch({required bool recovery, required bool stalled}) async {
    if (_busy || !ready.value || !canChange) return;
    if (stalled && _last != null) {
      _memory.fail(_last!, _now);
      unawaited(_save());
    }
    ready.value = false;
    await _run(compareAlternates: recovery);
  }

  final _sources = DeCandidates(
    profiles: () => rootBundle.loadString(VpnBook.asset),
    fetch: VpnNetwork.fetch,
  );
  String connectedVia = '';
  bool _attempted = false;

  Future<void> verify() async {
    if (!ready.value || !_vpn.currentStage.isConnected) {
      throw 'VPN nicht verfügbar.';
    }
  }

  Future<void> retry() async {
    _enabled = true;
    await _run();
  }

  String _reason(Object e) {
    if (e is VpnFailure) return e.detail;
    if (e is TimeoutException) return 'Zeitüberschreitung';
    if (e is FormatException) return 'ungültiges Format';
    if (e is MissingPluginException) return 'Android-Plugin fehlt';
    if (e is PlatformException &&
        RegExp(r'^[a-zA-Z0-9_-]{1,48}$').hasMatch(e.code)) {
      return 'Android: ${e.code}';
    }
    return e.runtimeType.toString();
  }

  Future<void> _initialize() async {
    if (_initialized) return;
    await _vpn
        .initialize(disconnectOnTaskRemoved: true)
        .timeout(const Duration(seconds: 15));
    _initialized = true;
    _vpn.stageStream.listen((s) {
      if (!s.isConnected) _lost();
    }, onError: (Object _) => _lost());
  }

  void _lost() {
    if (!ready.value) return;
    ready.value = false;
    message.value = 'VPN unterbrochen …';
    if (!_busy) unawaited(_run());
  }

  Future<void> _stop() async {
    if (!_initialized || (!_attempted && !_vpn.currentStage.isConnected))
      return;
    await _vpn.disconnect().timeout(const Duration(seconds: 20));
    if (_vpn.currentStage.isConnected) {
      throw const VpnFailure('Tunnel noch aktiv');
    }
    _attempted = false;
  }

  Future<void> _check() async {
    if (!_vpn.currentStage.isConnected)
      throw const VpnFailure('Tunnel getrennt');
    final code = VpnNetwork.country(
      await VpnNetwork.fetch(VpnNetwork.location),
    );
    if (!_vpn.currentStage.isConnected)
      throw const VpnFailure('Tunnel getrennt');
    if (code != 'DE') throw VpnFailure('Standort $code statt DE');
  }

  Future<bool> _connect(
    DeServer server, {
    required int seconds,
    required bool quick,
  }) async {
    _attempted = true;
    final started = await _vpn.connect(
      server.profile,
      'Stream Box TV DE',
      username: server.user,
      password: server.password,
      allowedPackages: const ['com.example.stream_box_tv'],
    );
    if (!started) {
      _enabled = false;
      _attempted = false;
      message.value =
          'V04 · VPN-Freigabe abgelehnt. Zum Wiederholen OK drücken.';
      return false;
    }
    for (var n = 0; n < seconds * 2; n++) {
      final stage = _vpn.currentStage;
      if (stage.isConnected) break;
      if (n > 1 && ['auth_failed', 'error', 'denied'].contains(stage.name)) {
        break;
      }
      await Future<void>.delayed(const Duration(milliseconds: 500));
    }
    if (!_vpn.currentStage.isConnected) {
      final state = _vpn.currentStage.name;
      if (state == 'auth_failed' && server.user != null) _sources.expire();
      throw VpnFailure('V05 · $state');
    }
    message.value = '${server.source} · IPinfo prüft den Standort …';
    try {
      await _check();
    } catch (e) {
      throw VpnFailure('L01 · ${_reason(e)}');
    }
    if (!_vpn.currentStage.isConnected) {
      throw const VpnFailure('V05 · Tunnel getrennt');
    }
    // A cached result never replaces the country or connection checks.
    reused = quick && _memory.quickStart(server.label, _now);
    if (reused) {
      mbps = null;
      return true;
    }
    message.value = 'DE · ${server.label} · Durchsatz wird gemessen …';
    mbps = await StreamSpeed.sample();
    if (!_vpn.currentStage.isConnected)
      throw const VpnFailure('V05 · Tunnel getrennt');
    return true;
  }

  void _accept(DeServer server) {
    _tunnelId = DateTime.now().microsecondsSinceEpoch;
    _last = server.label;
    connectedVia = server.source;
    message.value = 'DE · $connectedVia';
    ready.value = true;
  }

  Future<void> _run({bool compareAlternates = false}) async {
    if (_busy || !_enabled) return;
    _timer?.cancel();
    _busy = true;
    var step = 'V01 · OpenVPN-Start';
    const again = 'Neuer Versuch in 2 Minuten.';
    try {
      if (ready.value) {
        try {
          await _check();
          if (ready.value) return;
        } catch (error) {
          ready.value = false;
          message.value = 'L01 · ${_reason(error)}';
        }
      }
      if (_initialized) {
        step = 'V02 · Trennen';
        await _stop();
      }
      connectedVia = '';
      message.value = 'Deutsche VPN-Server werden gesucht …';
      final failures = <String, String>{};
      await for (final group in _sources.groups()) {
        step = 'V01 · OpenVPN-Start';
        await _initialize();
        step = 'V02 · Trennen';
        await _stop();
        canChange = group.length > 1;
        if (_prefs == null) {
          try {
            _prefs = await SharedPreferences.getInstance();
            _memory.restore(_prefs?.getString(_memoryKey));
          } catch (_) {}
        }
        final labels = _memory.rank(
          [for (final s in group) s.label],
          _last,
          _now,
        );
        DeServer lookup(String id) => group.firstWhere((s) => s.label == id);
        final pending = labels.map(lookup).toList();
        final trial = SpeedTrial();
        final clock = Stopwatch();
        var attempts = 0;
        bool returning = false;
        while (pending.isNotEmpty) {
          final server = pending.removeAt(0);
          step = 'V03 · ${server.source}';
          message.value = '${server.label} · Verbindung wird geprüft …';
          var badLogin = false;
          try {
            final seconds = returning || pending.isEmpty && trial.best == null
                ? 24
                : trial.best == null
                ? 12
                : 7;
            final quick =
                _last == null &&
                !returning &&
                attempts == 0 &&
                !compareAlternates;
            if (!await _connect(server, seconds: seconds, quick: quick)) return;
            if (reused) {
              _accept(server);
              return;
            }
            attempts++;
            final speed = mbps;
            final quality = speed == null
                ? null
                : _memory.score(server.label, speed, _now);
            if (quality != null) trial.rates[server.label] = quality;
            final stable =
                speed != null && _memory.stable(server.label, speed, _now);
            if (!clock.isRunning) clock.start();
            // A manual switch still picks the first available alternative.
            // Never compare a usable replacement against the stalled route.
            final done =
                returning ||
                (_last != null && !compareAlternates) ||
                pending.isEmpty ||
                (compareAlternates && pending.first.label == _last) ||
                _memory.recentFailure(pending.first.label, _now) ||
                _memory.proven(server.label, speed, _now) ||
                !LiveHealth.compare(
                  speed: quality,
                  stable:
                      stable && (_memory.live(server.label, _now) ?? 4) >= 4,
                  attempts: attempts,
                  elapsedMs: clock.elapsedMilliseconds,
                  recovering: compareAlternates,
                );
            if (done) {
              if (returning || trial.keep(server.label)) {
                _memory.remember(
                  server.label,
                  speed,
                  _now,
                  renewed: !stable || trial.rates.length > 1,
                );
                unawaited(_save());
                _accept(server);
                return;
              }
              returning = true;
              pending.insertAll(0, [lookup(trial.best!), server]);
            } else {
              if (speed == null && attempts == 1) {
                // Keep one verified fallback when the external probe is down.
                pending.add(server);
              }
              message.value =
                  '${server.label} · ${speed?.toStringAsFixed(1) ?? "–"} Mbit/s · Vergleich …';
            }
          } catch (e) {
            final why = e is VpnFailure ? e.detail : 'V03 · ${_reason(e)}';
            failures[server.source] =
                '${server.source} · ${server.label} · $why';
            badLogin = server.user != null && why.contains('auth_failed');
            if (why.startsWith('V05') && !badLogin) {
              _memory.fail(server.label, _now);
              unawaited(_save());
            }
            if (!returning &&
                trial.best != null &&
                (pending.isEmpty ||
                    (compareAlternates && pending.first.label == _last) ||
                    _memory.recentFailure(pending.first.label, _now) ||
                    clock.elapsedMilliseconds >= 12000)) {
              returning = true;
              for (final label in trial.rates.keys) {
                pending.insert(0, lookup(label));
              }
              final best = lookup(trial.best!);
              pending.remove(best);
              pending.insert(0, best);
            }
          }
          step = 'V02 · Trennen';
          await _stop();
          if (badLogin) break;
        }
        message.value = 'Weitere DE-Server werden gesucht …';
      }
      final first = failures['VPNBook'] ?? _sources.bookStatus;
      final second = failures['VPN Gate'] ?? _sources.gateStatus;
      message.value = '$first\n$second\n$again';
    } catch (e) {
      ready.value = false;
      message.value = '$step: ${_reason(e)}\n$again';
      if (_attempted && !step.startsWith('V02')) {
        try {
          await _stop();
        } catch (_) {
          message.value =
              '$step: ${_reason(e)} · V02: Trennen fehlgeschlagen\n$again';
        }
      }
    } finally {
      _busy = false;
      if (_enabled) {
        _timer = Timer(
          ready.value ? const Duration(minutes: 5) : const Duration(minutes: 2),
          _run,
        );
      }
    }
  }
}
