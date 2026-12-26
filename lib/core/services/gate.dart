import 'dart:convert';

class Gate {
  Gate(this.ip, this.score, this.config);
  final String ip;
  final int score;
  final String config;

  static List<Gate> parse(String csv) => inspect(csv).servers;

  static ({int total, int german, List<Gate> servers}) inspect(String csv) {
    final results = <String, Gate>{};
    var count = 0;
    var de = 0;
    for (final line in const LineSplitter().convert(csv)) {
      if (line.isEmpty || line.startsWith('#') || line.startsWith('*'))
        continue;
      final fields = line.split(',');
      if (fields.length < 15) continue;
      final country = fields[6].trim().toUpperCase();
      final ip = fields[1].trim();
      if (!RegExp(r'^[A-Z]{2}$').hasMatch(country) ||
          !publicIp(ip) ||
          int.tryParse(fields[2]) == null)
        continue;
      count++;
      if (country != 'DE') continue;
      de++;
      final payload = fields.last.trim();
      if (payload.isEmpty || payload.length > 96000) continue;
      try {
        final raw = utf8.decode(base64Decode(payload));
        final profile = rebuild(raw, ip);
        if (profile != null) {
          results[ip] = Gate(ip, int.parse(fields[2]), profile);
        }
      } on FormatException {
        continue;
      }
    }
    final servers = results.values.toList()
      ..sort((a, b) => b.score.compareTo(a.score));
    return (total: count, german: de, servers: servers);
  }

  static bool publicIp(String ip) {
    final parts = ip.split('.');
    if (parts.length != 4 ||
        parts.any(
          (v) =>
              !RegExp(r'^(0|[1-9][0-9]{0,2})$').hasMatch(v) ||
              int.parse(v) > 255,
        ))
      return false;
    final a = int.parse(parts[0]);
    final b = int.parse(parts[1]);
    return ![0, 10, 127].contains(a) &&
        a < 224 &&
        !(a == 100 && b >= 64 && b <= 127) &&
        !(a == 169 && b == 254) &&
        !(a == 172 && b >= 16 && b <= 31) &&
        !(a == 192 && [0, 168].contains(b)) &&
        !(a == 198 && [18, 19, 51].contains(b)) &&
        !(a == 203 && b == 0);
  }

  // Never pass arbitrary directives from a downloaded profile to OpenVPN.
  static String? rebuild(String raw, String ip) {
    final lines = const LineSplitter()
        .convert(raw)
        .map((s) => s.trim())
        .toList();
    String? option(String key) {
      final matches = lines.where(
        (s) => s.startsWith('$key ') || s.startsWith('$key	'),
      );
      return matches.length == 1
          ? matches.single.substring(key.length).trim()
          : null;
    }

    final remote = option('remote')?.split(RegExp(r'\s+'));
    if (remote == null || remote.length != 2 || remote.first != ip) return null;
    final port = int.tryParse(remote.last) ?? 0;
    final proto = option('proto');
    if (port < 1 ||
        port > 65535 ||
        !['tcp', 'tcp-client', 'udp'].contains(proto))
      return null;
    final cipher = option('cipher') ?? 'AES-128-CBC';
    final auth = option('auth') ?? 'SHA1';
    if (!['AES-128-CBC', 'AES-256-CBC'].contains(cipher) ||
        !['SHA1', 'SHA256', 'SHA512'].contains(auth))
      return null;
    final out = StringBuffer()
      ..writeln('client')
      ..writeln('dev tun')
      ..writeln('proto ${proto == "tcp" ? "tcp-client" : proto}')
      ..writeln('remote $ip $port')
      ..writeln('nobind')
      ..writeln('redirect-gateway def1')
      ..writeln('remote-cert-tls server')
      ..writeln('auth $auth')
      ..writeln('cipher $cipher')
      ..writeln('data-ciphers AES-256-GCM:AES-128-GCM:$cipher')
      ..writeln('data-ciphers-fallback $cipher');
    for (final tag in ['ca', 'cert', 'key']) {
      final start = lines.indexOf('<$tag>');
      final end = lines.indexOf('</$tag>');
      if (start < 0 || end < start + 4) return null;
      final pem = lines
          .sublist(start + 1, end)
          .where((s) => s.isNotEmpty)
          .toList();
      if (pem.length < 3) return null;
      final kind = tag == 'key'
          ? (pem.first.contains('RSA') ? 'RSA PRIVATE KEY' : 'PRIVATE KEY')
          : 'CERTIFICATE';
      if (pem.first != '-----BEGIN $kind-----' ||
          pem.last != '-----END $kind-----' ||
          pem
              .sublist(1, pem.length - 1)
              .any((s) => !RegExp(r'^[A-Za-z0-9+/=]+$').hasMatch(s)))
        return null;
      out
        ..writeln('<$tag>')
        ..writeln(pem.join('\n'))
        ..writeln('</$tag>');
    }
    return out.toString();
  }
}
