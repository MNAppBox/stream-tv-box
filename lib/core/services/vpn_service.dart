import 'dart:async';
import 'dart:convert';
import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:openvpn_flutter/openvpn_flutter.dart';
import 'gate.dart';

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

  Future<String> _get(String url, int limit) async {
    final client = http.Client();
    try {
      return await (() async {
        final req = http.Request('GET', Uri.parse(url))..followRedirects = false;
        final res = await client.send(req);
        if (res.statusCode != 200) throw const FormatException();
        final bytes = <int>[];
        await for (final chunk in res.stream) {
          if (bytes.length + chunk.length > limit) throw const FormatException();
          bytes.addAll(chunk);
        }
        return utf8.decode(bytes);
      })().timeout(const Duration(seconds: 12));
    } finally {
      client.close();
    }
  }

  Future<bool> _german() async {
    if (!_vpn.currentStage.isConnected) return false;
    final data = jsonDecode(await _get('https://ipinfo.io/json', 16384));
    return data['country'] == 'DE' && _vpn.currentStage.isConnected;
  }

  Future<void> verify() async {
    if (!ready.value || !_vpn.currentStage.isConnected) {
      throw 'VPN nicht verfügbar.';
    }
  }

  Future<void> retry() async {
    _enabled = true;
    await _run();
  }

  Future<void> _run() async {
    if (_busy || !_enabled) return;
    _timer?.cancel();
    _busy = true;
    try {
      if (!_initialized) {
        await _vpn.initialize(disconnectOnTaskRemoved: true);
        _initialized = true;
        _vpn.stageStream.listen((s) {
          if (!s.isConnected && ready.value) {
            ready.value = false;
            message.value = 'VPN unterbrochen …';
            if (!_busy) unawaited(_run());
          }
        });
      }
      if (ready.value) {
        if (await _german()) return;
        ready.value = false;
      }
      await _vpn.disconnect();
      message.value = 'Suche deutsche VPN-Gate-Server …';
      final list = Gate.parse(await _get('https://www.vpngate.net/api/iphone/', 8000000));
      if (list.isEmpty) {
        message.value = 'Kein passender DE-Server. Neuer Versuch in 2 Minuten.';
        return;
      }
      final first = _offset % list.length;
      final ordered = [...list.skip(first), ...list.take(first)];
      if (ordered.length > 1 && ordered.first.ip == _last) {
        ordered.add(ordered.removeAt(0));
      }
      for (final gate in ordered.take(4)) {
        _offset = list.indexOf(gate) + 1;
        message.value = 'Deutschland wird verbunden …';
        try {
          final started = await _vpn.connect(gate.config, 'Stream Box TV DE',
              allowedPackages: const ['com.example.stream_box_tv']);
          if (!started) {
            _enabled = false;
            message.value = 'VPN-Freigabe abgelehnt. Zum Wiederholen OK drücken.';
            return;
          }
          for (var i = 0; i < 40; i++) {
            await Future<void>.delayed(const Duration(milliseconds: 500));
            if (_vpn.currentStage.isConnected) break;
          }
          if (await _german()) {
            _last = gate.ip;
            message.value = 'DE · IPinfo';
            ready.value = true;
            return;
          }
        } catch (_) {
          // Skip unusable profiles without recording keys or addresses.
        }
        await _vpn.disconnect();
        await Future<void>.delayed(const Duration(seconds: 1));
      }
      message.value = 'Kein bestätigter DE-Ausgang. Neuer Versuch in 2 Minuten.';
    } catch (_) {
      ready.value = false;
      message.value = 'VPN oder Standortprüfung fehlgeschlagen. Neuer Versuch in 2 Minuten.';
      if (_initialized) {
        try {
          await _vpn.disconnect();
        } catch (_) {}
      }
    } finally {
      _busy = false;
      if (_enabled) {
        _timer = Timer(ready.value ? const Duration(minutes: 5)
            : const Duration(minutes: 2), _run);
      }
    }
  }
}
