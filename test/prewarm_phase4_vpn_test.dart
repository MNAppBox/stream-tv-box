import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:stream_box_tv/core/services/diagnostic_log.dart';
import 'package:stream_box_tv/core/services/vpn_lifecycle.dart';
import 'package:stream_box_tv/core/services/vpn_network.dart';

void main() {
  const wifi = VpnRouteState(network: 'w', vpn: false, validated: true);
  const vpn = VpnRouteState(network: 'v', vpn: true, validated: false);
  const unknown = VpnRouteState();
  const poll = Duration(milliseconds: 2);
  const limit = Duration(milliseconds: 250);

  test('Android VPN presence is separate from network validation', () {
    expect(vpn.isVpn, true);
    expect(vpn.isDirect, false);
    expect(wifi.isDirect, true);
    expect(unknown.isDirect, false);
    expect(unknown.isVpn, false);
    expect(const VpnRouteState(vpn: true).isVpn, false);
  });

  test('only typed native flags and a nonempty handle are accepted', () {
    final state = VpnRouteState.from({
      'network': 'x',
      'vpn': true,
      'validated': false,
      'privateDnsActive': false,
      'privateDnsStrict': true,
    });
    expect(state.isVpn, true);
    expect(state.validated, false);
    expect(state.privateDnsStrict, true);
    expect(state.privateDnsActive, false);
    expect(VpnRouteState.from({'network': '', 'vpn': true}).isVpn, false);
    expect(VpnRouteState.from({'network': 'x', 'vpn': 1}).isVpn, false);
    expect(VpnRouteState.from(null).isDirect, false);
  });

  test(
    'DE220: no geo request while the default route is still Wi-Fi',
    () async {
      var reads = 0;
      final result = await VpnRouteBarrier.wait(
        read: () async => ++reads < 3 ? wifi : vpn,
        accept: (state) => state.isVpn,
        stillCurrent: () => true,
        poll: poll,
        timeout: limit,
      );
      expect(result, vpn);
      expect(reads, 3);
    },
  );

  test('missing VPN default route fails closed', () async {
    final result = await VpnRouteBarrier.wait(
      read: () async => wifi,
      accept: (state) => state.isVpn,
      stillCurrent: () => true,
      poll: poll,
      timeout: const Duration(milliseconds: 20),
    );
    expect(result, null);
  });

  test('DE20: plugin callback late after disconnect returns', () async {
    var reads = 0;
    var pluginDown = false;
    final result = await VpnRouteBarrier.wait(
      read: () async {
        reads++;
        if (reads == 3) pluginDown = true;
        return reads < 2 ? vpn : wifi;
      },
      accept: (state) => pluginDown && state.isDirect,
      stillCurrent: () => true,
      poll: poll,
      timeout: limit,
    );
    expect(result, wifi);
    expect(reads, 3);
  });

  test('disconnected plugin does not override Android VPN transport', () async {
    final result = await VpnRouteBarrier.wait(
      read: () async => vpn,
      accept: (state) => state.isDirect,
      stillCurrent: () => true,
      poll: poll,
      timeout: const Duration(milliseconds: 20),
    );
    expect(result, null);
  });

  test('ambiguous Android snapshot does not unblock disconnect', () async {
    final result = await VpnRouteBarrier.wait(
      read: () async => unknown,
      accept: (state) => state.isDirect,
      stillCurrent: () => true,
      poll: poll,
      timeout: const Duration(milliseconds: 20),
    );
    expect(result, null);
  });

  test('obsolete mode must not consume a late valid snapshot', () async {
    var current = true;
    final result = await VpnRouteBarrier.wait(
      read: () async {
        current = false;
        return vpn;
      },
      accept: (state) => state.isVpn,
      stillCurrent: () => current,
      poll: poll,
      timeout: limit,
    );
    expect(result, null);
  });

  test('hung Android snapshot has a bounded wait', () async {
    final hung = Completer<VpnRouteState>();
    final result = await VpnRouteBarrier.wait(
      read: () => hung.future,
      accept: (state) => state.isVpn,
      stillCurrent: () => true,
      poll: poll,
      timeout: const Duration(milliseconds: 20),
    );
    expect(result, null);
    hung.complete(vpn);
  });

  test('country response belongs to the same Android VPN network', () {
    expect(vpn.sameVpn(const VpnRouteState(network: 'v', vpn: true)), true);
    expect(vpn.sameVpn(const VpnRouteState(network: 'new', vpn: true)), false);
    expect(vpn.sameVpn(wifi), false);
    expect(vpn.sameVpn(unknown), false);
  });

  test(
    'slow geo failure does not consume another full startup deadline',
    () async {
      var attempts = 0;
      Object? failure;
      try {
        await GeoRecheck.run(
          () async {
            attempts++;
            await Future<void>.delayed(const Duration(milliseconds: 30));
            throw const VpnFailure('Zeitüberschreitung', transient: true);
          },
          stillCurrent: () => true,
          delay: Duration.zero,
          maxRetryElapsed: const Duration(milliseconds: 10),
        );
      } catch (e) {
        failure = e;
      }
      expect(failure is VpnFailure, true);
      expect(attempts, 1);
    },
  );

  test('fast transient geo failure still receives one retry', () async {
    var attempts = 0;
    await GeoRecheck.run(
      () async {
        if (++attempts == 1) {
          throw const VpnFailure('DNS oder Netzwerk', transient: true);
        }
      },
      stillCurrent: () => true,
      delay: Duration.zero,
      maxRetryElapsed: limit,
    );
    expect(attempts, 2);
  });

  test('non-DE evidence is not ignored or retried', () async {
    var attempts = 0;
    Object? failure;
    try {
      await GeoRecheck.run(
        () async {
          attempts++;
          throw const VpnFailure('Standort PL statt DE');
        },
        stillCurrent: () => true,
        delay: Duration.zero,
        maxRetryElapsed: limit,
      );
    } catch (e) {
      failure = e;
    }
    expect(failure is VpnFailure, true);
    expect(attempts, 1);
  });

  test('unknown private DNS state is not fabricated and V02 is classified', () {
    final log = DiagnosticLog();
    log.add(
      Event.vpnRouteState,
      data: {
        Metric.vpnTransport: 1,
        Metric.vpnRoutePhase: 1,
        Metric.privateDnsActive: null,
        Metric.privateDnsStrict: 1,
      },
    );
    log.add(
      Event.vpnFailure,
      failure: Failure.classify('Tunnel noch aktiv oder Netzwerk unklar'),
    );
    final report = log.report();
    expect(report.contains('privateDnsActive='), false);
    expect(report.contains('privateDnsStrict=1'), true);
    expect(report.contains('error=disconnected'), true);
  });
}
