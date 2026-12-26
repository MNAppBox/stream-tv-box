import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:openvpn_flutter/openvpn_flutter.dart';

import 'de_provider.dart';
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
  double? mbps;
  String get route =>
      '${_last ?? connectedVia} · ${mbps?.toStringAsFixed(1) ?? "–"} Mbit/s';
  bool canChange = false;

  Future<void> changeRoute() async {
    if (_busy || !ready.value || !canChange) return;
    ready.value = false;
    await _run();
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

  Future<bool> _connect(DeServer server) async {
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
    for (var n = 0; n < 60; n++) {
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
    message.value = 'DE · ${server.label} · Durchsatz wird gemessen …';
    mbps = await StreamSpeed.sample();
    if (!_vpn.currentStage.isConnected)
      throw const VpnFailure('V05 · Tunnel getrennt');
    return true;
  }

  void _accept(DeServer server) {
    _last = server.label;
    connectedVia = server.source;
    message.value = 'DE · $connectedVia';
    ready.value = true;
  }

  Future<void> _run() async {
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
        final labels = StreamSpeed.order([
          for (final s in group) s.label,
        ], _last);
        final ordered = labels.map(
          (id) => group.firstWhere((s) => s.label == id),
        );
        final pending = ordered.toList();
        DeServer? previous;
        double? previousRate;
        bool compared = _last != null;
        while (pending.isNotEmpty) {
          final server = pending.removeAt(0);
          step = 'V03 · ${server.source}';
          message.value = '${server.source} · ${server.label} wird verbunden …';
          var badLogin = false;
          try {
            if (!await _connect(server)) return;
            if (!compared &&
                pending.isNotEmpty &&
                mbps != null &&
                mbps! < 1.5) {
              compared = true;
              previous = server;
              previousRate = mbps;
            } else if (previous == null ||
                mbps == null ||
                mbps! >= previousRate!) {
              _accept(server);
              return;
            } else {
              // Reconnect once to the better measured route. Recheck DE first.
              pending.insertAll(0, [previous, server]);
              previous = null;
            }
          } catch (e) {
            final why = e is VpnFailure ? e.detail : 'V03 · ${_reason(e)}';
            failures[server.source] =
                '${server.source} · ${server.label} · $why';
            badLogin = server.user != null && why.contains('auth_failed');
            if (previous != null && !badLogin) {
              pending.insert(0, previous);
              previous = null;
            }
          }
          step = 'V02 · Trennen';
          await _stop();
          await Future<void>.delayed(const Duration(milliseconds: 600));
          // All VPNBook servers use the same public login.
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
