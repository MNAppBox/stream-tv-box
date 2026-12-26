import 'dart:convert';

import 'package:stream_box_tv/core/services/stream_speed.dart';

import 'package:flutter_test/flutter_test.dart';
import 'package:stream_box_tv/core/services/de_provider.dart';
import 'package:stream_box_tv/core/services/gate.dart';
import 'package:stream_box_tv/core/services/vpn_network.dart';

const _html = '<p>Username: vpnbook. Password: test_9x7. Example</p>';
String _demo(String host) => jsonEncode([
  {
    'host': host,
    'port': 443,
    'text':
        'client\nproto tcp\nremote $host 443\nauth-user-pass\n'
        'up unwanted\n<ca>\n-----BEGIN CERTIFICATE-----\nQUJD\n'
        '-----END CERTIFICATE-----\n</ca>\n',
  },
]);
String _row(String country) {
  final config = StringBuffer('client\nproto tcp\nremote 8.8.8.8 443\n');
  for (final tag in ['ca', 'cert', 'key']) {
    final name = tag == 'key' ? 'PRIVATE KEY' : 'CERTIFICATE';
    config.writeln(
      '<$tag>\n-----BEGIN $name-----\nQUJD\n-----END $name-----\n</$tag>',
    );
  }
  return 'host,8.8.8.8,1,1,1,Country,$country,0,0,0,0,log,name,text,${base64Encode(utf8.encode(config.toString()))}';
}

void main() {
  test('UDP first, alternate German server before the same route', () {
    const ids = ['DE20 / 443', 'DE220 / 443', 'DE20 / 25000', 'DE220 / 25000'];
    expect(StreamSpeed.order(ids, null).first, ids[2]);
    expect(StreamSpeed.order(ids, ids[2]).first, ids[3]);
    expect(StreamSpeed.order(ids, ids[2]).last, ids[2]);
    expect(StreamSpeed.order([ids[0]], null), [ids[0]]);
  });
  test('HLS budget keeps headroom and limits peak quality', () {
    expect(StreamSpeed.target(null), '1400000');
    expect(StreamSpeed.target(0.7), 'min');
    expect(StreamSpeed.target(4), '2400000');
    expect(StreamSpeed.target(25), '8000000');
  });

  test('95 entries without Germany do not prevent an independent German connection', () async {
    final snapshot = List.filled(95, _row('PL')).join('\n');
    expect(Gate.inspect(snapshot).total, 95);
    expect(Gate.inspect(snapshot).german, 0);
    var requestedGate = false;
    final candidates = DeCandidates(
      profiles: () async => _demo('de20.vpnbook.com'),
      fetch: (url) async {
        if (url == VpnBook.page) return _html;
        requestedGate = true;
        return snapshot;
      },
    );
    final pick = (await candidates.groups().first).single;
    expect(pick.source, 'VPNBook');
    expect(pick.profile, contains('remote de20.vpnbook.com 443'));
    expect(pick.profile, isNot(contains('unwanted')));
    expect(pick.profile, isNot(contains('test_9x7')));
    expect(requestedGate, isFalse);
  });
  test('unavailable page falls back to actual DE only', () async {
    final candidates = DeCandidates(
      profiles: () async => _demo('de220.vpnbook.com'),
      fetch: (url) async {
        if (url == VpnBook.page) throw const VpnFailure('HTTP 403');
        return _row('DE');
      },
    );
    expect((await candidates.groups().first).single.source, 'VPN Gate');
    expect(candidates.bookStatus, contains('403'));
  });
  test('missing profile plus 95 non-DE rows stays closed', () async {
    final candidates = DeCandidates(
      profiles: () async => '[]',
      fetch: (_) async => List.filled(95, _row('PL')).join('\n'),
    );
    expect(await candidates.groups().toList(), isEmpty);
    expect(candidates.bookStatus, contains('B01'));
    expect(candidates.gateStatus, contains('G03'));
  });
  test('never trust foreign endpoints, ambiguous or hidden logins', () {
    expect(VpnBook.parse(_demo('us16.vpnbook.com'), 'demo'), isEmpty);
    expect(
      VpnBook.parse(
        _demo('de20.vpnbook.com').replaceFirst('remote de20', 'remote us16'),
        'demo',
      ),
      isEmpty,
    );
    expect(
      () => VpnBook.publishedPassword('<script>$_html</script>'),
      throwsA(isA<VpnFailure>()),
    );
    expect(
      () => VpnBook.publishedPassword(
        '$_html Username: vpnbook. Password: different.',
      ),
      throwsA(isA<VpnFailure>()),
    );
    expect(
      VpnBook.publishedPassword(
        'Username <code>vpnbook</code> Copy Password <code>abc1234</code> Copy',
      ),
      'abc1234',
    );
  });
  test('fallback after both primary and backup are discovered', () async {
    final candidates = DeCandidates(
      profiles: () async => _demo('de20.vpnbook.com'),
      fetch: (url) async => url == VpnBook.page ? _html : _row('DE'),
    );
    expect((await candidates.groups().toList()).map((g) => g.first.source), [
      'VPNBook',
      'VPN Gate',
    ]);
  });
}
