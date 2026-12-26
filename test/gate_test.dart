import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:stream_box_tv/core/services/gate.dart';
import "package:stream_box_tv/core/services/vpn_network.dart";

void main() {
  String fixture(String ip, String country, int score) {
    final raw = StringBuffer(
      'client\nproto tcp\nremote $ip 443\nup unwanted\n',
    );
    for (final tag in ['ca', 'cert', 'key']) {
      final label = tag == 'key' ? 'PRIVATE KEY' : 'CERTIFICATE';
      raw.writeln(
        '<$tag>\n-----BEGIN $label-----\nQUJD\n-----END $label-----\n</$tag>',
      );
    }
    return 'host,$ip,$score,4,0,Country,$country,0,0,0,0,log,name,text,${base64Encode(utf8.encode(raw.toString()))}';
  }

  test('DE only, score order, no imported execution directives', () {
    final gates = Gate.parse(
      [
        fixture('8.8.8.8', 'DE', 1),
        fixture('1.1.1.1', 'DE', 2),
        fixture('9.9.9.9', 'PL', 3),
        fixture('127.0.0.1', 'DE', 4),
        fixture('192.168.0.1', 'DE', 5),
        'invalid',
      ].join('\n'),
    );
    expect(gates.map((g) => g.ip), ['1.1.1.1', '8.8.8.8']);
    expect(gates.first.config, isNot(contains('unwanted')));
  });

  test('no fallback to other countries or invalid input', () {
    expect(Gate.parse(fixture('8.8.8.8', 'US', 1)), isEmpty);
    expect(Gate.parse('host,1.1.1.1,1,1,1,x,DE,0,0,0,0,x,x,x,!!!'), isEmpty);
  });
  test('unreadable list, no Germany, and invalid German config differ', () {
    expect(Gate.inspect('<html>error</html>').total, 0);
    final noDe = Gate.inspect(fixture('9.9.9.9', 'PL', 10));
    expect(noDe.total, 1);
    expect(noDe.german, 0);
    final broken = Gate.inspect('host,1.1.1.1,1,1,1,x,DE,0,0,0,0,x,x,x,!!!');
    expect(broken.german, 1);
    expect(broken.servers, isEmpty);
  });

  test('country normalization and CRLF', () {
    final csv = '*vpn_servers\r\n${fixture("1.1.1.1", " de ", 7)}\r\n*';
    expect(Gate.inspect(csv).servers.length, 1);
  });

  test('HTTPS redirects stay on the original host', () {
    final start = VpnNetwork.feed;
    expect(VpnNetwork.redirect(start, '/api/iphone/'), start);
    for (final target in [
      'http://www.vpngate.net/',
      '//example.org/x',
      'https://www.vpngate.net:1234/x',
      'https://user@www.vpngate.net/',
    ]) {
      expect(
        () => VpnNetwork.redirect(start, target),
        throwsA(isA<VpnFailure>()),
      );
    }
  });

  test('IPinfo must return an explicit country', () {
    expect(VpnNetwork.country('{"country":"DE"}'), 'DE');
    expect(VpnNetwork.country('{"country":"PL"}'), 'PL');
    expect(() => VpnNetwork.country('{}'), throwsA(isA<VpnFailure>()));
  });
}
