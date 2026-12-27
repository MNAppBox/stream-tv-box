import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:stream_box_tv/core/services/diagnostic_log.dart';
import 'package:stream_box_tv/core/services/vpn_network.dart';

void main() {
  test('VPN timing survives detail eviction without duplicate geo samples', () {
    final log = DiagnosticLog(capacity: 1);
    log.add(Event.vpnGeo, data: {Metric.geoMs: 7824});
    log.add(Event.vpnReady, data: {Metric.geoMs: 7824, Metric.tunnelMs: 1623});
    log.add(Event.settings);
    expect(log.report().contains('VPN-Tunnel: n=1 · P50=1623 ms'), true);
    expect(log.report().contains('VPN-Länderprüfung: n=1 · P50=7824 ms'), true);
  });
  test('missing times stay unknown', () {
    final log = DiagnosticLog()..add(Event.vpnReady);
    expect(log.report().contains('VPN-Tunnel: keine Messung'), true);
  });
  test('ready cannot substitute for playing', () {
    final log = DiagnosticLog()
      ..add(
        Event.playback,
        data: {
          Metric.playerState: 3,
          Metric.playIntent: 1,
          Metric.suppression: 1,
          Metric.playing: 0,
          Metric.intentReason: -1,
        },
      );
    expect(
      log.report().contains('Erstes Bild + laufender Player: keine Messung'),
      true,
    );
    expect(log.report().contains('intentReason=-1'), false);
  });
  test('slow primary cannot override valid non-German fallback', () async {
    final primary = Completer<String>();
    final code = await VpnNetwork.firstCountry(
      () => primary.future,
      delay: Duration.zero,
      fallback: () async => '{"country":"PL"}',
    );
    primary.complete('{"country":"DE"}');
    expect(code, 'PL');
  });
}
