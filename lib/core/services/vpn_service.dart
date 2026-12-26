import 'dart:async';

import 'package:shared_preferences/shared_preferences.dart';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:openvpn_flutter/openvpn_flutter.dart';

import 'de_provider.dart';
import 'live_health.dart';
import 'stream_speed.dart';
import 'tunnel_wait.dart';
import 'vpn_network.dart';

class VpnService {
  static const playlistUrl = 'https://iptv-org.github.io/iptv/countries/de.m3u';
  static final instance = VpnService._();
  VpnService._();

  final _vpn = OpenVPN();
  final _failures = SourceFailures();
  final _clock = Stopwatch()..start();
  void playbackStarted() => _failures.clear();
  bool confirmSourceFailure(String url) =>
      ready.value &&
      !_busy &&
      _failures.confirm(url, _clock.elapsedMilliseconds);
  final ready = ValueNotifier(false);
  final message = ValueNotifier('VPN wird vorbereitet …');
  bool _busy = false, _enabled = true, _initialized = false;
  Timer? _timer;
  String? _last;
  final _memory = RouteMemory();
  static const _memoryKey = 'de.speed.14';
  SharedPreferences? _prefs;
  int get _now => DateTime.now().millisecondsSinceEpoch;
  Future<void> _restore() async {
    if (_prefs != null) return;
    try {
      _prefs = await SharedPreferences.getInstance();
      _memory.restore(_prefs?.getString(_memoryKey));
    } catch (_) {}
  }

  Future<void> _save() async {
    try {
      await _prefs?.setString(_memoryKey, _memory.encode());
    } catch (_) {}
  }

  int _tunnelId = 0;
  int get tunnelId => _tunnelId;
  double? get mbps => recentHls;
  String get route => _last ?? connectedVia;
  final _elapsed = Stopwatch();
  int _attempts = 0, _checkMs = 0;
  final _handshakes = Stopwatch(), _disconnects = Stopwatch();
  String _previous = '';

  String timings = '', vpnTime = '';
  String _seconds(int ms) => (ms / 1000).toStringAsFixed(1);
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

  Future<void> changeRoute() => _switch(stalled: false);

  Future<void> recoverPlayback({required bool stalled}) =>
      _switch(stalled: stalled);

  Future<void> _switch({required bool stalled}) async {
    if (_busy || !ready.value || !canChange) return;
    if (stalled && _last != null) {
      _memory.fail(_last!, _now);
      unawaited(_save());
    }
    ready.value = false;
    await _run(rotate: true);
  }

  final _sources = DeCandidates(
    profiles: () => rootBundle.loadString(VpnBook.asset),
    fetch: VpnNetwork.fetch,
  );
  String connectedVia = '';
  bool _attempted = false;

  Future<void> verify() async {
    if (!ready.value || !_vpn.currentStage.isConnected) {
      // A caller may observe the disconnected stage before the plugin's
      // stage event arrives. Invalidate the verified state immediately.
      if (ready.value) {
        // verify can be called from a widget's initState. Defer the
        // notification until the current synchronous build has finished.
        await Future<void>.value();
        if (ready.value && !_vpn.currentStage.isConnected) _lost();
      }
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

  int _connectionGeneration = 0;
  void _lost() {
    _connectionGeneration++;
    if (!ready.value) return;
    ready.value = false;
    message.value = 'VPN unterbrochen …';
    if (!_busy) unawaited(_run());
  }

  Future<void> _stop() async {
    if (!_initialized || (!_attempted && !_vpn.currentStage.isConnected))
      return;
    _disconnects.start();
    try {
      await _vpn.disconnect().timeout(const Duration(seconds: 20));
    } finally {
      _disconnects.stop();
    }
    if (_vpn.currentStage.isConnected) {
      throw const VpnFailure('Tunnel noch aktiv');
    }
    _attempted = false;
  }

  String _provider = '';
  Future<void> _check() async {
    final generation = _connectionGeneration;
    if (!_vpn.currentStage.isConnected)
      throw const VpnFailure('Tunnel getrennt');
    final code = await VpnNetwork.locate(
      onProvider: (name) => _provider = name,
    );
    if (!_vpn.currentStage.isConnected || generation != _connectionGeneration)
      throw const VpnFailure('Tunnel getrennt');
    if (code != 'DE') throw VpnFailure('Standort $code statt DE');
  }

  Future<bool> _connect(DeServer server, {required bool lastCandidate}) async {
    _handshakes.start();
    final startMs = _handshakes.elapsedMilliseconds;
    try {
      return await _startTunnel(server, lastCandidate, startMs);
    } finally {
      _handshakes.stop();
    }
  }

  Future<bool> _startTunnel(
    DeServer server,
    bool lastCandidate,
    int startMs,
  ) async {
    _attempts++;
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
    final stageClock = Stopwatch()..start();
    final policy = TunnelWait(
      lastCandidate: lastCandidate,
      recentWaitMs: _memory.recentStageWait(server.label, _now),
    );
    while (true) {
      final stage = _vpn.currentStage;
      final action = policy.observe(
        elapsedMs: stageClock.elapsedMilliseconds,
        stage: stage.name,
        connected: stage.isConnected,
      );
      if (action == TunnelWaitAction.connected) break;
      if (action != TunnelWaitAction.wait) {
        if (stage.name == 'auth_failed' && server.user != null) {
          _sources.expire();
        }
        throw VpnFailure(
          'V05 · ${stage.name} (${_seconds(stageClock.elapsedMilliseconds)} s)',
        );
      }
      await Future<void>.delayed(const Duration(milliseconds: 100));
    }
    stageClock.stop();
    _handshakes.stop();
    message.value = '${server.label} · Standortprüfung …';
    final check = Stopwatch()..start();
    try {
      final generation = _connectionGeneration;
      await GeoRecheck.run(
        _check,
        stillCurrent: () =>
            _vpn.currentStage.isConnected &&
            generation == _connectionGeneration,
        delay: const Duration(milliseconds: 350),
      );
    } catch (e) {
      throw VpnFailure('L01 · ${_reason(e)}');
    } finally {
      check.stop();
      _checkMs += check.elapsedMilliseconds;
    }
    if (!_vpn.currentStage.isConnected) {
      throw const VpnFailure('V05 · Tunnel getrennt');
    }
    final handshake = _handshakes.elapsedMilliseconds - startMs;
    final now = _now;
    _memory.connectedIn(server.label, handshake, now);
    _memory.stageWaitIn(server.label, stageClock.elapsedMilliseconds, now);
    _memory.readyIn(server.label, handshake + check.elapsedMilliseconds, now);
    return true;
  }

  void _accept(DeServer server) {
    _failures.clear();
    _tunnelId = DateTime.now().microsecondsSinceEpoch;
    _elapsed.stop();
    vpnTime = '${_seconds(_elapsed.elapsedMilliseconds)} s';
    final open = _handshakes.elapsedMilliseconds;
    final stop = _disconnects.elapsedMilliseconds;
    final other = (_elapsed.elapsedMilliseconds - open - stop - _checkMs)
        .clamp(0, 99999999)
        .toInt();
    timings =
        'VPN $vpnTime · ×$_attempts\n'
        'Tunnel ${_seconds(open)} s · Geo ${_seconds(_checkMs)} s ($_provider)\n'
        'Trennen ${_seconds(stop)} s · Rest ${_seconds(other)} s'
        '${_previous.isEmpty ? "" : "\nZuletzt: $_previous"}';
    _memory.verified(server.label, _now);
    unawaited(_save());
    _last = server.label;
    connectedVia = server.source;
    message.value = 'DE · $connectedVia';
    ready.value = true;
  }

  Future<void> _run({bool rotate = false}) async {
    if (_busy || !_enabled) return;
    _timer?.cancel();
    _busy = true;
    _elapsed
      ..reset()
      ..start();
    _attempts = _checkMs = 0;
    _handshakes.reset();
    _disconnects.reset();
    _previous = '';
    _provider = '';
    var step = 'V01 · OpenVPN-Start';
    const again = 'Neuer Versuch in 2 Minuten.';
    try {
      if (ready.value) {
        try {
          final generation = _connectionGeneration;
          final tunnel = _tunnelId;
          await GeoRecheck.run(
            _check,
            stillCurrent: () =>
                ready.value &&
                _vpn.currentStage.isConnected &&
                generation == _connectionGeneration &&
                tunnel == _tunnelId,
          );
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
      // Fetch public profiles while Android initializes the VPN plugin.
      final history = _restore();
      final init = _initialize().then<Object?>(
        (_) => null,
        onError: (Object e) => e,
      );
      await for (final group in _sources.groups()) {
        step = 'V01 · OpenVPN-Start';
        final error = await init;
        if (error != null) throw error;
        step = 'V02 · Trennen';
        await _stop();
        canChange = group.length > 1;
        await history;
        final labels = _memory.connectionOrder(
          [for (final s in group) s.label],
          rotate ? _last : null,
          _now,
        );
        DeServer lookup(String id) => group.firstWhere((s) => s.label == id);
        final pending = labels.map(lookup).toList();
        var refreshedLogin = false;
        while (pending.isNotEmpty) {
          final server = pending.removeAt(0);
          step = 'V03 · ${server.source}';
          message.value = '${server.label} · Versuch ${_attempts + 1} …';
          var badLogin = false;
          try {
            // Stop at the first connected tunnel with a verified German exit.
            if (!await _connect(server, lastCandidate: pending.isEmpty)) return;
            _accept(server);
            return;
          } catch (e) {
            final why = e is VpnFailure ? e.detail : 'V03 · ${_reason(e)}';
            failures[server.source] =
                '${server.source} · ${server.label} · $why';
            badLogin = server.user != null && why.contains('auth_failed');
            final failed = '${server.label} · $why';
            _previous = _previous.isEmpty ? failed : '$_previous\n$failed';
            if (RouteMemory.rememberFailure(why)) {
              _memory.fail(server.label, _now);
              unawaited(_save());
            }
          }
          step = 'V02 · Trennen';
          await _stop();
          if (badLogin) {
            if (!refreshedLogin && server.cachedLogin) {
              refreshedLogin = true;
              message.value = 'VPNBook · Zugang wird aktualisiert …';
              final fresh = await _sources.refreshAfterAuth(
                server,
                pending.map((s) => s.label),
              );
              if (fresh.isNotEmpty) {
                pending
                  ..clear()
                  ..addAll(fresh);
                continue;
              }
            }
            break;
          }
        }
        message.value = 'Weitere DE-Server werden gesucht …';
      }
      await init;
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
