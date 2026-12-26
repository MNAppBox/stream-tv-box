import 'package:flutter_test/flutter_test.dart';
import 'package:stream_box_tv/core/services/tunnel_resume.dart';
import 'package:stream_box_tv/core/services/vpn_network.dart';

void main() {
  const wait = TunnelResumeAction.wait;
  const play = TunnelResumeAction.play;
  const hold = TunnelResumeAction.hold;
  TunnelResumeAction take(
    TunnelResume gate, {
    bool verified = true,
    bool foreground = true,
    bool stopped = true,
    bool busy = false,
  }) => gate.take(
    verified: verified,
    foreground: foreground,
    stopped: stopped,
    busy: busy,
  );

  test('no connection interruption means no resumption', () {
    final gate = TunnelResume();
    expect(take(gate), wait);
    expect(gate.pending, false);
  });

  test('an active channel never opens before verified German connectivity', () {
    final gate = TunnelResume();
    expect(gate.begin(automatic: true), true);
    for (var i = 0; i < 10; i++) {
      expect(take(gate, verified: false), wait);
      expect(gate.pending, true);
    }
    expect(take(gate), play);
    expect(gate.pending, false);
    expect(take(gate), wait);
  });

  test('authorization received before stop completion is retained', () {
    final gate = TunnelResume()..begin(automatic: true);
    expect(take(gate, stopped: false), wait);
    expect(gate.pending, true);
    expect(take(gate), play);
  });

  test('a background screen cannot consume a verified reconnect', () {
    final gate = TunnelResume()..begin(automatic: true);
    expect(take(gate, foreground: false), wait);
    expect(take(gate, foreground: true), play);
  });

  test('an active server rotation must finish before the restart', () {
    final gate = TunnelResume()..begin(automatic: true);
    expect(take(gate, busy: true), wait);
    expect(take(gate, busy: false), play);
  });

  test('a paused or previously failed channel remains manual', () {
    final gate = TunnelResume()..begin(automatic: false);
    expect(take(gate, verified: false), wait);
    expect(take(gate), hold);
    expect(take(gate), wait);
  });

  test('explicit play while waiting cannot bypass VPN verification', () {
    final gate = TunnelResume()..begin(automatic: false);
    gate.requestPlay();
    expect(take(gate, verified: false), wait);
    expect(take(gate, stopped: false), wait);
    expect(take(gate), play);
  });

  test('a stop failure keeps a manual retry rather than automatic restart', () {
    final gate = TunnelResume()..begin(automatic: true);
    gate.hold();
    expect(take(gate, stopped: false), wait);
    expect(take(gate), hold);
  });

  test('duplicate loss events cannot overwrite a paused intent', () {
    final gate = TunnelResume()..begin(automatic: false);
    expect(gate.begin(automatic: true), false);
    expect(take(gate), hold);
  });

  test('duplicate loss events cannot clear an explicit play request', () {
    final gate = TunnelResume()..begin(automatic: false);
    gate.requestPlay();
    expect(gate.begin(automatic: false), false);
    expect(take(gate), play);
  });

  test('the next real disconnect has its own intent', () {
    final gate = TunnelResume()..begin(automatic: true);
    expect(take(gate), play);
    expect(gate.begin(automatic: false), true);
    expect(take(gate), hold);
    expect(gate.begin(automatic: true), true);
    expect(take(gate), play);
  });

  test(
    'new connection can survive one transient geographic lookup failure',
    () async {
      var generation = 7, calls = 0;
      final original = generation;
      await GeoRecheck.run(
        () async {
          if (++calls == 1) {
            throw const VpnFailure('DNS oder Netzwerk', transient: true);
          }
        },
        stillCurrent: () => generation == original,
        delay: Duration.zero,
      );
      expect(calls, 2);
      generation++;
      try {
        await GeoRecheck.run(
          () async => calls++,
          stillCurrent: () => generation == original,
          delay: Duration.zero,
        );
        throw StateError('stale tunnel accepted');
      } on VpnFailure catch (error) {
        expect(error.detail, 'Tunnel getrennt');
      }
      expect(calls, 2);
    },
  );
}
