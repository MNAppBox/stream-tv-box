import 'dart:convert';

import 'gate.dart';
import 'vpn_network.dart';

class DeServer {
  const DeServer(
    this.source,
    this.label,
    this.profile, {
    this.password,
    this.cachedLogin = false,
  });
  final String source, label, profile;
  final String? password;
  // Only an in-memory credential from an earlier lookup can be refreshed
  // immediately after an authentication rejection.
  final bool cachedLogin;
  String? get user => password == null ? null : 'vpnbook';
}

/// Only publicly advertised, personal-use German OpenVPN profiles.
class VpnBook {
  static const asset = 'assets/auto_de.json';
  static const hosts = ['de20.vpnbook.com', 'de220.vpnbook.com'];
  static final page = Uri.https('www.vpnbook.com', '/freevpn/openvpn');

  // Accept the published login text only. Never read an image or solve a challenge.
  static String publishedPassword(String html) {
    final text = html
        .replaceAll(
          RegExp(
            r'<(script|style)\b[^>]*>.*?</\1>',
            caseSensitive: false,
            dotAll: true,
          ),
          ' ',
        )
        .replaceAll(RegExp(r'<[^>]+>'), ' ')
        .replaceAll(RegExp(r'&nbsp;|&#160;|&#xA0;', caseSensitive: false), ' ')
        .replaceAll(RegExp(r'\s+'), ' ');
    final found =
        RegExp(
              r'\bUsername\s*:?\s*vpnbook\b[\s.:-]*(?:Copy\s*)?Password\s*:?\s*([A-Za-z0-9_-]{5,32})(?=\s|\.|$)',
              caseSensitive: false,
            )
            .allMatches(text)
            .map((m) => m[1]!)
            .where(
              (v) => ![
                'password',
                'loading',
                'updated',
                'hidden',
                'please',
                'image',
                'click',
                'show',
                'reveal',
                'vpnbook',
              ].contains(v.toLowerCase()),
            )
            .toSet();
    if (found.length != 1) {
      throw const VpnFailure('öffentliche Zugangsdaten nicht eindeutig');
    }
    return found.single;
  }

  static List<DeServer> parse(String json, String password) {
    final rows = jsonDecode(json);
    if (rows is! List || rows.length > 8) {
      throw const VpnFailure('Profilformat unbekannt');
    }
    final result = <String, DeServer>{};
    for (final item in rows) {
      if (item is! Map) continue;
      final host = item['host'], port = item['port'], raw = item['text'];
      if (host is! String ||
          !hosts.contains(host) ||
          port is! int ||
          ![443, 25000].contains(port) ||
          raw is! String ||
          raw.length > 131072)
        continue;
      final profile = _clean(raw, host, port);
      if (profile == null) continue;
      final id = '${host.split(".").first.toUpperCase()} / $port';
      result[id] = DeServer('VPNBook', id, profile, password: password);
    }
    final values = result.values.toList();
    values.sort((a, b) {
      final order = (a.label.endsWith('/ 443') ? 0 : 1).compareTo(
        b.label.endsWith('/ 443') ? 0 : 1,
      );
      return order != 0 ? order : a.label.compareTo(b.label);
    });
    return values;
  }

  // Rebuild a minimal profile, never executing arbitrary downloaded directives.
  static String? _clean(String raw, String host, int port) {
    final lines = const LineSplitter()
        .convert(raw)
        .map((line) => line.trim())
        .where(
          (line) =>
              line.isNotEmpty && !line.startsWith('#') && !line.startsWith(';'),
        )
        .toList();
    List<String> options(String name) => lines
        .where((line) => line.split(RegExp(r'\s+')).first == name)
        .toList();
    final remotes = options('remote');
    if (remotes.isEmpty) return null;
    final tcp = port == 443;
    final expected = tcp
        ? ['tcp', 'tcp-client', 'tcp4', 'tcp4-client']
        : ['udp', 'udp4'];
    final proto = options('proto');
    if (proto.length > 1) return null;
    final common = proto.isEmpty ? '' : proto.first.split(RegExp(r'\s+')).last;
    var valid = false;
    for (final entry in remotes) {
      final fields = entry.split(RegExp(r'\s+'));
      if (fields.length < 3 || fields[2] != '$port') continue;
      if (fields[1].toLowerCase() != host && !Gate.publicIp(fields[1]))
        continue;
      final protocol =
          fields.length > 3 &&
              !fields[3].startsWith('#') &&
              !fields[3].startsWith(';')
          ? fields[3]
          : common;
      if (expected.contains(protocol)) valid = true;
    }
    if (!valid || options('auth-user-pass').isEmpty) return null;
    final buf = StringBuffer()
      ..writeln('client')
      ..writeln('dev tun')
      ..writeln('proto ${tcp ? "tcp-client" : "udp"}')
      ..writeln('remote $host $port')
      ..writeln('nobind')
      ..writeln('auth-user-pass')
      ..writeln('remote-cert-tls server')
      ..writeln('redirect-gateway def1')
      ..writeln('resolv-retry 6')
      ..writeln('connect-retry-max 1')
      ..writeln('verb 3');
    final safeOptions = [
      RegExp(r'^auth SHA(1|256|384|512)$'),
      RegExp(r'^key-direction [01]$'),
      RegExp(r'^verify-x509-name [a-zA-Z0-9._-]{1,120} (name|name-prefix)$'),
      RegExp(r'^tls-version-min 1\.[23]$'),
      RegExp(r'^tun-mtu [0-9]{3,4}$'),
      RegExp(r'^mssfix [0-9]{3,4}$'),
    ];
    for (final line in lines) {
      if (safeOptions.any((r) => r.hasMatch(line))) buf.writeln(line);
    }
    // Preserve certificate constraints or skip an unsupported profile.
    for (final key in [
      'verify-x509-name',
      'tls-version-min',
      'auth',
      'key-direction',
    ]) {
      if (options(key).any((line) => !safeOptions.any((r) => r.hasMatch(line))))
        return null;
    }
    if (options('peer-fingerprint').isNotEmpty ||
        options('tls-verify').isNotEmpty)
      return null;
    bool cert = false, key = false;
    for (final tag in ['ca', 'cert', 'key', 'tls-auth', 'tls-crypt']) {
      final start = lines.indexOf('<$tag>');
      final end = lines.indexOf('</$tag>');
      if (start < 0 && end < 0 && tag != 'ca') continue;
      if (start < 0 || end <= start + 3) return null;
      var block = lines.sublist(start + 1, end);
      if (tag == 'cert' && block.first.startsWith('Certificate:')) {
        final begin = block.indexOf('-----BEGIN CERTIFICATE-----');
        if (begin < 1) return null;
        block = block.sublist(begin);
        if (block.length < 3) return null;
      }
      final kind = tag.startsWith('tls-')
          ? 'OpenVPN Static key V1'
          : tag == 'key'
          ? (block.first.contains('RSA') ? 'RSA PRIVATE KEY' : 'PRIVATE KEY')
          : 'CERTIFICATE';
      if (block.first != '-----BEGIN $kind-----' ||
          block.last != '-----END $kind-----' ||
          block
              .skip(1)
              .take(block.length - 2)
              .any((line) => !RegExp(r'^[A-Za-z0-9+/=]+$').hasMatch(line)))
        return null;
      if (tag == 'cert') cert = true;
      if (tag == 'key') key = true;
      buf
        ..writeln('<$tag>')
        ..writeln(block.join('\n'))
        ..writeln('</$tag>');
    }
    if (cert != key) return null;
    return buf.toString();
  }
}

/// Session-local discovery cache, independent of the current request scope.
/// Public credentials are never written to disk.
class DeDiscoveryCache {
  String? password;
  DateTime? fetchedAt;
  List<DeServer>? gateServers;
  DateTime? gateAt;
}

class DeCandidates {
  DeCandidates({
    required this.profiles,
    required this.fetch,
    DateTime Function()? now,
    DeDiscoveryCache? cache,
  }) : _now = now ?? DateTime.now,
       _cache = cache ?? DeDiscoveryCache();
  final Future<String> Function() profiles;
  final Future<String> Function(Uri) fetch;
  final DateTime Function() _now;
  final DeDiscoveryCache _cache;
  String bookStatus = '', gateStatus = '';
  void expire() {
    _cache.password = null;
    _cache.fetchedAt = null;
  }

  Future<List<DeServer>> book() async {
    bookStatus = 'B01 · Profile fehlen';
    try {
      final raw = await profiles();
      if (raw.length > 1024 * 1024 || raw.trim() == '[]') return [];
      bookStatus = 'B02 · Profil ungültig';
      final parsed = VpnBook.parse(raw, '');
      if (parsed.isEmpty) return [];
      bookStatus = 'B03 · VPNBook';
      final now = _now();
      final fetched = _cache.fetchedAt;
      final cached =
          _cache.password != null &&
          fetched != null &&
          !now.isBefore(fetched) &&
          now.difference(fetched) < const Duration(minutes: 30);
      if (!cached) {
        expire();
        _cache.password = VpnBook.publishedPassword(await fetch(VpnBook.page));
        _cache.fetchedAt = _now();
      }
      final values = [
        for (final server in parsed)
          DeServer(
            server.source,
            server.label,
            server.profile,
            password: _cache.password!,
            cachedLogin: cached,
          ),
      ];
      bookStatus = 'VPNBook · ${values.length} Profile';
      return values;
    } catch (e) {
      if (e is VpnFailure) bookStatus += ': ${e.detail}';
      return [];
    }
  }

  /// Refresh only a previously cached public password. A freshly retrieved
  /// password or an unchanged new response must not trigger another attempt.
  /// The ordered allowlist excludes endpoints already tried in this cycle.
  Future<List<DeServer>> refreshAfterAuth(
    DeServer rejected,
    Iterable<String> remaining,
  ) async {
    if (rejected.source != 'VPNBook' ||
        rejected.password == null ||
        !rejected.cachedLogin)
      return [];
    expire();
    final fresh = await book();
    if (fresh.isEmpty || fresh.first.password == rejected.password) {
      expire();
      return [];
    }
    final order = [rejected.label, ...remaining].toSet();
    final byLabel = {for (final server in fresh) server.label: server};
    return [
      for (final id in order)
        if (byLabel.containsKey(id)) byLabel[id]!,
    ];
  }

  Future<List<DeServer>> gate() async {
    gateStatus = 'G01 · VPN Gate';
    final now = _now();
    final at = _cache.gateAt;
    final cached = _cache.gateServers;
    if (at != null && cached != null && !now.isBefore(at) &&
        now.difference(at) < Duration(minutes: cached.isEmpty ? 1 : 5)) {
      gateStatus = 'VPN Gate · ${cached.length} DE-Server (Cache)';
      return List.of(cached);
    }
    try {
      final data = await fetch(VpnNetwork.feed);
      final report = Gate.inspect(data);
      gateStatus = report.total == 0
          ? 'G02 · Keine Serverdaten'
          : report.german == 0
          ? 'G03 · Kein DE-Server unter ${report.total} Einträgen'
          : report.servers.isEmpty
          ? 'G04 · Keine passenden Profile'
          : 'VPN Gate · ${report.servers.length} DE-Server';
      final values = [
        for (final gate in report.servers.take(4))
          DeServer(
            'VPN Gate',
            'DE Gate ${gate.ip}',
            gate.config,
          ),
      ];
      _cache.gateServers = List.unmodifiable(values);
      _cache.gateAt = _now();
      return values;
    } catch (e) {
      if (e is VpnFailure) gateStatus += ': ${e.detail}';
      return [];
    }
  }

  // A provider with zero or invalid candidates must never end the search.
  Stream<List<DeServer>> groups() async* {
    bookStatus = '';
    gateStatus = '';
    final primary = await book();
    if (primary.isNotEmpty) yield primary;
    final backup = await gate();
    if (backup.isNotEmpty) yield backup;
  }
}
