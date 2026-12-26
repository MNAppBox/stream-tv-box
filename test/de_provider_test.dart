import 'dart:convert';

import 'package:stream_box_tv/core/services/stream_speed.dart';
import 'package:stream_box_tv/core/services/live_health.dart';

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
  test('verified route persists without inventing probe throughput', () {
    const a = 'DE20 / 25000', b = 'DE220 / 443';
    final memory = RouteMemory()..verified(b, 100);
    final loaded = RouteMemory()..restore(memory.encode());
    expect(loaded.rank([a, b], null, 101).first, b);
    expect(loaded.live(b, 101), null);
    expect(loaded.rank([a, b], b, 102).first, a);
    loaded.fail(b, 103);
    expect(loaded.rank([a, b], null, 104).first, a);
    loaded.verified('foreign', 105);
    expect(loaded.encode(), isNot(contains('foreign')));
  });
  test('only a slow first media transfer changes a subsequent seed', () {
    final history = ChannelStart();
    history.record(1, 0, 1210, 2000);
    expect(history.seed(1, 10, 1800000), 1800000);
    history.record(1, 20, 6000, 7000);
    expect(history.seed(1, 21, 1800000), 1800000);
    history.record(1, 25, 1200, 8100);
    expect(history.seed(1, 26, 1800000), 550000);
    expect(history.seed(2, 26, 1800000), 1800000);
    expect(history.seed(1, 26, 400000), 400000);
    expect(history.seed(1, 900025, 1800000), 1800000);
    history.record(1, 900026, 1000, 6000);
    history.record(1, 900030, 1000, 2200);
    expect(history.seed(1, 900031, 1800000), 1800000);
  });
  test('quick start requires recent playback on the same measured route', () {
    const id = 'DE20 / 25000';
    final m = RouteMemory()..remember(id, 4.5, 0, renewed: true);
    expect(m.quickStart(id, 100), isFalse);
    m.recordLive(id, 7.4, 1000);
    final r = RouteMemory()..restore(m.encode());
    expect(r.quickStart(id, 1001), isTrue);
    expect(r.quickStart('DE220 / 443', 1001), isFalse);
    expect(r.quickStart(id, 301000), isFalse);
    expect(r.quickStart(id, 999), isFalse);
    r.fail(id, 2000);
    expect(r.quickStart(id, 2001), isFalse);
  });
  test('weak or expired probes do not skip measurement', () {
    const id = 'DE20 / 25000';
    final m = RouteMemory()
      ..remember(id, 1.1, 0, renewed: true)
      ..recordLive(id, 7.4, 1);
    expect(m.quickStart(id, 2), isFalse);
    m.remember(id, 4.5, 100, renewed: true);
    m.recordLive(id, 7.4, 900100);
    expect(m.quickStart(id, 900101), isFalse);
  });
  test('HLS median ignores repeat notifications and short sessions', () {
    final window = PlaybackWindow();
    double? record(int ms, int count, double rate) =>
        window.observe(ms, count, rate, 5, playing: true);
    expect(record(0, 1, 6), null);
    expect(record(5000, 2, 7), null);
    expect(record(10000, 3, 80), null);
    expect(record(15000, 4, 5), null);
    expect(record(20000, 4, 5), null);
    expect(record(21000, 5, 4), 6.0);
    expect(record(30000, 5, 5), null);
  });
  test('pause or stall clears earlier observations', () {
    final window = PlaybackWindow();
    for (var n = 1; n <= 4; n++) {
      window.observe(n * 6000, n, 8, 7, playing: true);
    }
    window.observe(26000, 4, 8, 0, playing: false);
    expect(window.observe(30000, 5, 7, 4, playing: true), null);
  });
  test('verified playback expires and never stores a URL', () {
    const a = 'DE20 / 25000', b = 'DE220 / 443';
    final m = RouteMemory()..remember(a, 3, 0, renewed: true);
    expect(m.recordLive(b, 7, 5), isTrue);
    expect(m.recordLive(b, 8, 10), isFalse);
    expect(m.recordLive('https://cdn.test/?token=secret', 7, 5), isFalse);
    expect(m.recordLive(a, double.nan, 5), isFalse);
    expect(m.encode(), isNot(contains('secret')));
    final r = RouteMemory()..restore(m.encode());
    expect(r.rank([a, b], null, 10).first, b);
    expect(r.proven(b, 2.9, 10), isTrue);
    expect(r.proven(b, 0.8, 10), isFalse);
    expect(r.proven(b, null, 10), isFalse);
    expect(r.live(b, 900005), null);
    expect(r.rank([a, b], null, 900005).first, a);
    r.fail(b, 15);
    expect(r.live(b, 16), null);
    expect(r.recordLive(b, 7, 20), isFalse);
    expect(r.recordLive(b, 7, 600015), isTrue);
  });
  test('HLS affects ranking within bounds, raw probe stays unchanged', () {
    const a = 'DE20 / 25000', b = 'DE220 / 443';
    final m = RouteMemory()
      ..recordLive(a, 1, 0)
      ..recordLive(b, 20, 0);
    expect(m.score(a, 10, 5), 7.0);
    expect(m.score(b, 4, 5), 5.0);
    expect(m.score(b, 4, 900000), 4.0);
    expect(m.rank([a, b], b, 5).first, a);
  });
  test('try another host before repeating a weak cached host', () {
    const a = 'DE20 / 443', b = 'DE20 / 25000', c = 'DE220 / 25000';
    final m = RouteMemory()..remember(a, 2.9, 0, renewed: true);
    expect(m.rank([a, b, c], null, 1), [a, c, b]);
    m.fail(c, 2);
    expect(m.rank([a, b, c], null, 3), [a, b, c]);
  });

  test('three stalls of three seconds in a minute trigger one switch', () {
    final window = StallWindow()
      ..completed(4000, 3000)
      ..completed(12000, 2000);
    expect(window.repeated(16000, 3000), isFalse);
    window.completed(16000, 3000);
    expect(window.repeated(22000, 2999), isFalse);
    expect(window.repeated(22000, 3000), isTrue);
    expect(window.repeated(65000, 3100), isFalse);
    for (final canSwitch in [true, false]) {
      expect(
        LiveHealth.decide(
          error: '',
          rendered: true,
          segments: 4,
          waitingMs: 3000,
          repeatedStalls: true,
          canSwitch: canSwitch,
        ),
        canSwitch ? LiveAction.switchRoute : LiveAction.wait,
      );
    }
    window.clear();
    expect(window.repeated(25000, 4500), isFalse);
  });
  test('HLS links include case-insensitive paths and format parameters', () {
    expect(LiveHealth.handles('https://cdn.test/v.M3U8?t=1'), isTrue);
    expect(LiveHealth.handles('https://cdn.test/v?fmt=hls'), isTrue);
    expect(LiveHealth.handles('https://cdn.test/v?output=m3u8'), isTrue);
    expect(LiveHealth.handles('https://cdn.test/live.ts'), isFalse);
    expect(LiveHealth.handles('https://cdn.test/live.mp4?t=.m3u8'), isFalse);
    expect(LiveHealth.handles('file:///v.m3u8'), isFalse);
    expect(LiveHealth.handles('bad url'), isFalse);
  });
  test('2.9 Mbit/s seeds the estimate but is not a permanent cap', () {
    expect(LiveHealth.initialEstimate(2.9), 1305000);
    expect(LiveHealth.initialEstimate(0.1), 400000);
    expect(LiveHealth.initialEstimate(50), 1800000);
    expect(LiveHealth.initialEstimate(null), 900000);
    expect(LiveHealth.initialEstimate(double.nan), 900000);
  });
  test('recheck a slow cached winner and bound the comparison', () {
    bool check(
      double? rate, {
      bool stable = true,
      int n = 1,
      int ms = 0,
      bool recovery = false,
    }) => LiveHealth.compare(
      speed: rate,
      stable: stable,
      attempts: n,
      elapsedMs: ms,
      recovering: recovery,
    );
    expect(check(2.9), isTrue);
    expect(check(null), isTrue);
    expect(check(4), isFalse);
    expect(check(4, stable: false), isTrue);
    expect(check(6, stable: false), isFalse);
    expect(check(2.9, n: 2, recovery: true), isFalse);
    expect(check(2.9, n: 3), isFalse);
    expect(check(2.9, ms: 12000), isFalse);
  });
  LiveAction decision(
    int ms, {
    bool frame = false,
    int segments = 0,
    String error = '',
    bool alternate = true,
  }) => LiveHealth.decide(
    error: error,
    rendered: frame,
    waitingMs: ms,
    segments: segments,
    canSwitch: alternate,
  );
  test('no media switches once, then shows a bounded failure', () {
    expect(decision(15999), LiveAction.wait);
    expect(decision(16000), LiveAction.switchRoute);
    expect(decision(16000, alternate: false), LiveAction.stop);
    expect(decision(100, error: 'Netzwerk'), LiveAction.switchRoute);
  });
  test('media arriving without frames gets a compatibility attempt', () {
    expect(decision(21999, segments: 1), LiveAction.wait);
    expect(decision(22000, segments: 1), LiveAction.compatibility);
    expect(decision(0, error: 'Decoder'), LiveAction.compatibility);
    expect(decision(0, error: 'Format'), LiveAction.compatibility);
  });
  test('rebuffer timeout starts only after playback', () {
    expect(decision(13999, frame: true, segments: 4), LiveAction.wait);
    expect(decision(14000, frame: true, segments: 4), LiveAction.switchRoute);
    expect(
      decision(14000, frame: true, segments: 4, alternate: false),
      LiveAction.stop,
    );
  });
  test('no route rotation for HTTP, TLS, DRM and VPN failures', () {
    for (final e in [
      'HTTP 401',
      'HTTP 403',
      'HTTP 404',
      'HTTP 429',
      'HTTP 503',
      'TLS',
      'DRM',
      'VPN',
    ]) {
      expect(decision(0, error: e), LiveAction.stop);
    }
  });
  test('a stalled winner loses priority across sessions', () {
    const weak = 'DE220 / 443', other = 'DE20 / 25000';
    final memory = RouteMemory()
      ..remember(weak, 2.9, 100, renewed: true)
      ..fail(weak, 200);
    final restored = RouteMemory()..restore(memory.encode());
    expect(restored.stable(weak, 2.9, 250), isFalse);
    expect(restored.rank([weak, other], null, 250).first, other);
  });

  test(
    '2.7 Mbit/s triggers comparison, strong links or three samples stop',
    () {
      final trial = SpeedTrial();
      trial.rates['first'] = 2.7;
      expect(trial.enough(2.7), isFalse);
      trial.rates['next'] = 5;
      expect(trial.keep('first'), isFalse);
      expect(trial.keep('next'), isTrue);
      expect(trial.enough(6), isTrue);
      trial.rates['other'] = 4.9;
      expect(trial.enough(4.9), isTrue);
      expect(trial.keep('other'), isTrue);
    },
  );

  test('preferred route expires and failures move to the end', () {
    const a = 'DE20 / 25000', b = 'DE220 / 443';
    final memory = RouteMemory()..remember(b, 4, 0, renewed: true);
    final restored = RouteMemory()..restore(memory.encode());
    expect(restored.rank([a, b], null, 100).first, b);
    expect(restored.stable(b, 3, 100), isTrue);
    expect(restored.stable(b, 2, 100), isFalse);
    expect(restored.stable(b, 4, 1200000), isFalse);
    expect(restored.rank([a, b], null, 7200000).first, a);
    restored.fail(a, 200);
    expect(restored.rank([a, b], null, 300).first, b);
    expect(restored.rank([a, b], b, 300).first, a);
  });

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
