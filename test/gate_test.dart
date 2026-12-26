import 'dart:convert';
import 'package:flutter_test/flutter_test.dart';
import 'package:stream_box_tv/core/services/gate.dart';

void main() {
  String fixture(String ip, String country, int score) {
    final raw = StringBuffer('client\nproto tcp\nremote $ip 443\nup unwanted\n');
    for (final tag in ['ca', 'cert', 'key']) {
      final label = tag == 'key' ? 'PRIVATE KEY' : 'CERTIFICATE';
      raw.writeln('<$tag>\n-----BEGIN $label-----\nQUJD\n-----END $label-----\n</$tag>');
    }
    return 'host,$ip,$score,4,0,Country,$country,0,0,0,0,log,name,text,${base64Encode(utf8.encode(raw.toString()))}';
  }

  test('DE only, score order, no imported execution directives', () {
    final gates = Gate.parse([
      fixture('8.8.8.8', 'DE', 1),
      fixture('1.1.1.1', 'DE', 2),
      fixture('9.9.9.9', 'PL', 3),
      fixture('127.0.0.1', 'DE', 4),
      fixture('192.168.0.1', 'DE', 5),
      'invalid',
    ].join('\n'));
    expect(gates.map((g) => g.ip), ['1.1.1.1', '8.8.8.8']);
    expect(gates.first.config, isNot(contains('unwanted')));
  });

  test('no fallback to other countries or invalid input', () {
    expect(Gate.parse(fixture('8.8.8.8', 'US', 1)), isEmpty);
    expect(Gate.parse('host,1.1.1.1,1,1,1,x,DE,0,0,0,0,x,x,x,!!!'), isEmpty);
  });
}
