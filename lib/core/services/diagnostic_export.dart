import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:flutter/services.dart';

/// LAN-only, short-lived sharing of an already composed diagnostic snapshot.
/// Does not access the playlist, journal files, or VPN transport.
class DiagnosticExport {
  static const _channel = MethodChannel('stream_box_tv/report_export');
  static const lifetime = Duration(minutes: 5);
  static const maxChars = 220000;

  static void _validate(String report) {
    if (report.trim().isEmpty || report.length > maxChars) {
      throw ArgumentError('Ungültiger Bericht');
    }
  }

  static Future<bool> save(String report) async {
    _validate(report);
    return await _channel.invokeMethod<bool>('save', {'report': report}) ??
        false;
  }

  static Future<DiagnosticLanSession> start(String report) async {
    _validate(report);
    final entries = await _channel.invokeListMethod<Object?>('lanAddresses');
    for (final entry in entries ?? const []) {
      if (entry is! Map) continue;
      final address = entry['address'];
      final prefix = entry['prefix'];
      if (address is! String || prefix is! int) continue;
      final lan = DiagnosticLanAddress.parse(address, prefix);
      if (lan == null) continue;
      HttpServer server;
      try {
        server = await HttpServer.bind(lan.address, 0);
      } on SocketException {
        continue;
      }
      try {
        return DiagnosticLanSession._(server, lan, report);
      } catch (_) {
        await server.close(force: true);
        rethrow;
      }
    }
    throw StateError('Kein lokales WLAN/LAN verfügbar');
  }
}

class DiagnosticLanAddress {
  DiagnosticLanAddress._(this.address, this.prefix);

  final InternetAddress address;
  final int prefix;

  static bool _private(InternetAddress address) {
    final bytes = address.rawAddress;
    return address.type == InternetAddressType.IPv4 &&
        (bytes[0] == 10 ||
            (bytes[0] == 172 && bytes[1] >= 16 && bytes[1] <= 31) ||
            (bytes[0] == 192 && bytes[1] == 168));
  }

  static DiagnosticLanAddress? parse(String value, int prefix) {
    final ip = InternetAddress.tryParse(value);
    if (ip == null || !_private(ip) || prefix < 1 || prefix > 30) return null;
    return DiagnosticLanAddress._(ip, prefix);
  }

  bool allows(InternetAddress peer) {
    if (!_private(peer)) return false;
    final a = address.rawAddress;
    final b = peer.rawAddress;
    var bits = prefix;
    for (var i = 0; i < 4 && bits > 0; i++) {
      final take = min(bits, 8);
      final mask = (0xff << (8 - take)) & 0xff;
      if ((a[i] & mask) != (b[i] & mask)) return false;
      bits -= take;
    }
    return true;
  }
}

class DiagnosticLanSession {
  DiagnosticLanSession._(this._server, this._lan, String report)
      : _body = utf8.encode(report),
        _token = _newToken() {
    _server.idleTimeout = const Duration(seconds: 10);
    _timer = Timer(DiagnosticExport.lifetime, () => unawaited(close()));
    _server.listen(
      (request) => unawaited(_serve(request)),
      onError: (Object _) => unawaited(close()),
      onDone: () => unawaited(close()),
    );
  }

  final HttpServer _server;
  final DiagnosticLanAddress _lan;
  List<int> _body;
  final String _token;
  late final Timer _timer;
  final _closed = Completer<void>();
  final _age = Stopwatch()..start();
  bool _closing = false;
  int _inFlight = 0;

  static String _newToken() {
    final random = Random.secure();
    return List.generate(16, (_) => random.nextInt(256))
        .map((b) => b.toRadixString(16).padLeft(2, '0'))
        .join();
  }

  Uri get url => Uri(
    scheme: 'http',
    host: _lan.address.address,
    port: _server.port,
    path: '/$_token',
  );
  Future<void> get closed => _closed.future;

  Future<void> _serve(HttpRequest request) async {
    final response = request.response;
    var counted = false;
    try {
      response.persistentConnection = false;
      response.headers
        ..set('Cache-Control', 'no-store')
        ..set('Referrer-Policy', 'no-referrer')
        ..set('X-Content-Type-Options', 'nosniff')
        ..set('X-Frame-Options', 'DENY')
        ..set('Content-Security-Policy', "default-src 'none'; frame-ancestors 'none'");
      final peer = request.connectionInfo?.remoteAddress;
      final host = request.headers.value(HttpHeaders.hostHeader);
      final path = request.uri.path;
      if (_closing ||
          _age.elapsed >= DiagnosticExport.lifetime ||
          peer == null ||
          !_lan.allows(peer) ||
          host != '${_lan.address.address}:${_server.port}' ||
          request.method != 'GET' ||
          request.uri.hasQuery ||
          (path != '/$_token' &&
              path != '/$_token/text' &&
              path != '/$_token/download')) {
        response.statusCode = HttpStatus.notFound;
      } else if (_inFlight >= 2) {
        response.statusCode = HttpStatus.serviceUnavailable;
      } else {
        _inFlight++;
        counted = true;
        if (path == '/$_token') {
          response.headers.contentType = ContentType('text', 'html', charset: 'utf-8');
          response.write('''
<!doctype html><html lang="de"><head><meta charset="utf-8">
<meta name="viewport" content="width=device-width, initial-scale=1">
<title>Stream Box TV – Fehlerbericht</title></head><body>
<h1>Stream Box TV</h1><p>Lokaler Fehlerbericht</p>
<p><a href="/$_token/download">TXT herunterladen</a></p>
<p><a href="/$_token/text">Bericht öffnen / kopieren</a></p>
<p>Der Link ist nur kurzzeitig gültig. Keine Daten werden hochgeladen.</p>
</body></html>''');
        } else {
          response.headers.contentType = ContentType('text', 'plain', charset: 'utf-8');
          if (path.endsWith('/download')) {
            response.headers.set('Content-Disposition',
                'attachment; filename="Stream-Box-TV-Fehlerbericht.txt"');
          }
          response.contentLength = _body.length;
          response.add(_body);
        }
      }
      await response.close().timeout(const Duration(seconds: 10));
    } catch (_) {
      // No request URLs or peer addresses are written to the journal.
      try {
        await response.close().timeout(const Duration(seconds: 1));
      } catch (_) {}
    } finally {
      if (counted) _inFlight--;
    }
  }

  Future<void> close() async {
    if (_closing) return closed;
    _closing = true;
    _timer.cancel();
    _age.stop();
    _body = const [];
    try {
      await _server.close(force: true);
    } catch (_) {
      // Shutdown is best effort; the closed gate still denies new requests.
    } finally {
      if (!_closed.isCompleted) _closed.complete();
    }
  }
}
