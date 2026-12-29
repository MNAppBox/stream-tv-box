import 'dart:async';
import 'dart:convert';
import 'package:flutter/services.dart';
import 'package:stream_box_tv/core/services/active_vpn_diagnostics.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:stream_box_tv/core/services/network_discovery_evidence.dart';

Map<String, Object> row({
  int mask = 1, bool internet = true, bool validated = true,
  bool notVpn = true, bool isDefault = false,
}) => {
  'capabilities': true, 'isDefault': isDefault, 'transportMask': mask,
  'internet': internet, 'validated': validated, 'notVpn': notVpn,
};

Map<String, Object> capture(List<Map<String,Object>> rows, int eligible, {
  bool listed = false, String defaultState = 'vpn',
}) => {
  'status': 'ok', 'networkCount': rows.length, 'eligibleCount': eligible,
  'defaultState': defaultState, 'defaultListed': listed, 'networks': rows,
};

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('stream_box_tv/active_diagnostics');
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  tearDown(() => messenger.setMockMethodCallHandler(channel, null));

  test('manual capture owns the shared test slot and retains eight snapshots', () async {
    final engine = ActiveVpnDiagnostics.instance;
    final pending = Completer<Object?>();
    messenger.setMockMethodCallHandler(channel, (call) async {
      expect(call.method, 'discover');
      return pending.future;
    });
    final first = engine.captureNetworkDiscovery();
    expect(engine.busy, true);
    expect(await engine.captureNetworkDiscovery(), 'busy');
    pending.complete(capture([row()], 1));
    expect(await first, 'ok');
    expect(engine.busy, false);

    messenger.setMockMethodCallHandler(channel, (call) async =>
        capture([row()], 1));
    for (var i = 0; i < 9; i++) {
      expect(await engine.captureNetworkDiscovery(), 'ok');
    }
    final history = jsonDecode(engine.export)['networkDiscovery'] as List;
    expect(history.length, 8);
    expect(history.last['source'], 'manual');
    expect(history.last['selection'], 'unique');
  });

  test('zero visible candidates distinguished from an empty list', () {
    final empty = NetworkDiscoveryEvidence.decode(capture([], 0));
    expect(empty['selection'], 'noEligibleNetwork');
    expect(empty['networkCount'], 0);
    final onlyVpn = NetworkDiscoveryEvidence.decode(capture([
      row(mask: 16, notVpn: false, isDefault: true),
    ], 0, listed: true));
    expect(onlyVpn['networkCount'], 1);
    expect(onlyVpn['selection'], 'noEligibleNetwork');
    final details = (onlyVpn['networks'] as List).single as Map;
    expect(details['excludedBy'], ['notVpnCapabilityMissing', 'vpnTransport']);
  });

  test('unique and ambiguous use original eligibility rules', () {
    expect(NetworkDiscoveryEvidence.decode(capture([row()], 1))['selection'],
        'unique');
    expect(NetworkDiscoveryEvidence.decode(capture([
      row(), row(mask: 4),
    ], 2))['selection'], 'ambiguous');
  });

  test('explicit exclusion reasons for nonvalidated or unavailable metadata', () {
    final raw = capture([
      row(internet: false, validated: false),
      {'isDefault': false, 'capabilities': false},
    ], 0);
    final details = NetworkDiscoveryEvidence.decode(raw)['networks'] as List;
    expect(details[0]['excludedBy'], ['noInternetCapability', 'notValidated']);
    expect(details[1]['excludedBy'], ['capabilitiesUnavailable']);
  });

  test('rejects inconsistent counts and unknown flags', () {
    for (final raw in [
      capture([row()], 0),
      capture([row(mask: 32)], 1),
      capture([row(isDefault: true)], 1),
      capture([row(isDefault: true)], 1, listed: true, defaultState: 'none'),
      capture(List.generate(17, (_) => row()), 17),
      {...capture([row()], 1), 'eligibleCount': '1'},
    ]) {
      expect(NetworkDiscoveryEvidence.decode(raw), {'status': 'invalid'});
    }
  });

  test('does not forward any untrusted platform address or identifier', () {
    final raw = capture([
      {...row(), 'ip': 'private', 'handle': 'private', 'ssid': 'private'},
    ], 1)..['networkId'] = 'private';
    final output = NetworkDiscoveryEvidence.decode(raw);
    expect(output.toString(), isNot(contains('private')));
    expect(output['selection'], 'unique');
  });

  test('route changes and native errors remain explicit', () {
    for (final status in ['busy', 'error', 'routeChanged', 'tooManyNetworks',
      'deadline', 'cancelled']) {
      expect(NetworkDiscoveryEvidence.decode({
        'status': status, 'networks': [row()],
      }), {'status': status});
    }
  });
}
