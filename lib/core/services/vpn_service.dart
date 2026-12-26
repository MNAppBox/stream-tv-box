import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:openvpn_flutter/openvpn_flutter.dart';

import 'gate.dart';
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
  int _offset = 0;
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

  Future<void> _run() async {
    if (_busy || !_enabled) return;
    _timer?.cancel();
    _busy = true;
    var step = 'V01 · OpenVPN-Start';
    const again = 'Neuer Versuch in 2 Minuten.';
    try {
      if (ready.value) {
        step = 'L01 · IPinfo';
        try {
          await _check();
          if (ready.value) return;
        } catch (e) {
          ready.value = false;
          message.value = '$step: ${_reason(e)}';
        }
      }
      if (_initialized) {
        step = 'V02 · Trennen';
        await _stop();
      }
      step = 'G01 · VPN-Gate-Abruf';
      message.value = 'VPN Gate: Serverliste wird geladen …';
      final csv = await VpnNetwork.fetch(VpnNetwork.feed);
      step = 'G02 · Serverliste';
      final report = Gate.inspect(csv);
      final list = report.servers;
      if (report.total == 0) {
        throw const VpnFailure('keine lesbaren Serverdaten');
      }
      if (report.german == 0) {
        message.value =
            'G03 · Kein DE-Server unter ${report.total} Einträgen.\n$again';
        return;
      }
      if (list.isEmpty) {
        message.value =
            'G04 · DE-Einträge: ${report.german}, kein kompatibles Profil.\n$again';
        return;
      }
      step = 'V01 · OpenVPN-Start';
      message.value = 'OpenVPN wird gestartet …';
      await _initialize();
      step = 'V02 · Trennen';
      await _stop();
      final first = _offset % list.length;
      final ordered = [...list.skip(first), ...list.take(first)];
      if (ordered.length > 1 && ordered.first.ip == _last) {
        ordered.add(ordered.removeAt(0));
      }
      final candidates = ordered.take(4).toList();
      var lastFailure = '';
      for (var i = 0; i < candidates.length; i++) {
        final gate = candidates[i];
        _offset = list.indexOf(gate) + 1;
        step = 'V03 · OpenVPN';
        message.value = 'Verbinde DE-Server ${i + 1}/${candidates.length} …';
        try {
          _attempted = true;
          final started = await _vpn.connect(
            gate.config,
            'Stream Box TV DE',
            allowedPackages: const ['com.example.stream_box_tv'],
          );
          if (!started) {
            _enabled = false;
            _attempted = false;
            message.value =
                'V04 · VPN-Freigabe abgelehnt. Zum Wiederholen OK drücken.';
            return;
          }
          step = 'V05 · Tunnel';
          for (var n = 0; n < 60 && !_vpn.currentStage.isConnected; n++) {
            await Future<void>.delayed(const Duration(milliseconds: 500));
          }
          if (!_vpn.currentStage.isConnected) {
            throw VpnFailure('Status ${_vpn.currentStage.name}');
          }
          step = 'L01 · IPinfo';
          message.value = 'IPinfo: Standort wird geprüft …';
          await _check();
          if (!_vpn.currentStage.isConnected)
            throw const VpnFailure('Tunnel getrennt');
          _last = gate.ip;
          message.value = 'DE · IPinfo';
          ready.value = true;
          return;
        } catch (e) {
          lastFailure = '$step: ${_reason(e)}';
        }
        step = 'V02 · Trennen';
        await _stop();
        await Future<void>.delayed(const Duration(seconds: 1));
      }
      message.value = '$lastFailure\n$again';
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
