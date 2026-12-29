import 'package:flutter_test/flutter_test.dart';
import 'package:stream_box_tv/core/services/smart_route.dart';
import 'package:stream_box_tv/core/services/tunnel_resume.dart';

const url = 'https://example.test/channel.m3u8?secret=private';
const other = 'https://example.test/other.m3u8';
const now = 1000000000;
const auto = SmartMode.automatic;

bool compare(
  SmartSelection s, {
  SmartMode mode = auto,
  String source = url,
  bool vpn = false,
  bool rendered = false,
  bool beforeMedia = true,
  String error = 'HTTP 403',
}) => s.compare(
  mode: mode,
  source: source,
  vpn: vpn,
  rendered: rendered,
  beforeMedia: beforeMedia,
  error: error,
);

void main() {
  test('unknown source can reuse ready VPN without learning a requirement', () {
    final s = SmartSelection(url, SmartPreference.unknown, reuseReadyVpn: true);
    expect(s.wantsVpn(auto), true);
    expect(s.wantsVpn(SmartMode.direct), false);
    expect(s.success(auto, url, true), null);
    expect(s.preference, SmartPreference.unknown);
    expect(compare(s, vpn: true), true);
    expect(s.wantsVpn(auto), false);
    expect(compare(s), false);
    expect(s.success(auto, url, false), SmartPreference.direct);
  });

  test('known direct source never inherits VPN; reset clears reuse', () {
    final direct = SmartSelection(url, SmartPreference.direct, reuseReadyVpn: true);
    expect(direct.wantsVpn(auto), false);
    final unknown = SmartSelection(url, SmartPreference.unknown, reuseReadyVpn: true);
    unknown.resetComparison();
    expect(unknown.wantsVpn(auto), false);
  });

  test('unknown and direct-confirmed sources do not start VPN', () {
    for (final p in [SmartPreference.unknown, SmartPreference.direct]) {
      final s = SmartSelection(url, p);
      expect(s.wantsVpn(auto), false);
      expect(s.wantsVpn(SmartMode.always), true);
      expect(s.wantsVpn(SmartMode.direct), false);
    }
  });

  test('cached VPN preference is immediate and manual direct overrides it', () {
    final s = SmartSelection(url, SmartPreference.vpn);
    expect(s.wantsVpn(auto), true);
    expect(s.wantsVpn(SmartMode.direct), false);
  });

  test('one comparison only after eligible actual direct startup failure', () {
    final s = SmartSelection(url, SmartPreference.unknown);
    expect(compare(s), true);
    expect(s.wantsVpn(auto), true);
    expect(compare(s), false);
    expect(compare(s, vpn: true), false);
    expect(s.success(auto, url, true), SmartPreference.vpn);
    expect(s.success(auto, url, true), null);
  });

  test('a failed direct attempt without success is not a classification', () {
    final memory = SmartRouteMemory();
    final s = SmartSelection(url, memory.read(url, now));
    expect(compare(s), true);
    expect(memory.read(url, now), SmartPreference.unknown);
    expect(s.success(auto, other, true), null);
    expect(s.success(auto, url, false), null);
  });

  test('manual VPN success alone is not evidence that VPN is necessary', () {
    final s = SmartSelection(url, SmartPreference.unknown);
    expect(s.success(SmartMode.always, url, true), null);
    expect(compare(s, mode: SmartMode.always, vpn: true), false);
    expect(compare(s, mode: SmartMode.direct), false);
  });

  test('confirmed cached VPN playback renews evidence only in automatic mode', () {
    final memory = SmartRouteMemory();
    memory.record(url, SmartPreference.vpn, now);
    final later = now + SmartRouteMemory.vpnTtl - 1;
    final s = SmartSelection(url, memory.read(url, later));
    expect(s.success(auto, other, true), null);
    expect(s.success(SmartMode.always, url, true), null);
    final confirmed = s.success(auto, url, true);
    expect(confirmed, SmartPreference.vpn);
    expect(memory.record(url, confirmed!, later), true);
    expect(memory.read(url, now + SmartRouteMemory.vpnTtl), SmartPreference.vpn);
    expect(s.success(auto, url, true), null);
  });

  test('direct success overrides an old VPN preference', () {
    final s = SmartSelection(url, SmartPreference.vpn);
    expect(compare(s, vpn: true, error: 'Netzwerk'), true);
    expect(s.wantsVpn(auto), false);
    expect(compare(s), false);
    expect(s.success(auto, url, false), SmartPreference.direct);
    s.resetComparison();
    expect(s.wantsVpn(auto), false);
  });

  test(
    'no automatic route change for HTTP authentication or server errors',
    () {
      for (final error in [
        'HTTP 401',
        'HTTP 404',
        'HTTP 410',
        'HTTP 429',
        'HTTP 441',
        'HTTP 500',
        'HTTP 503',
        'TLS',
        'DRM',
        'Decoder',
        'Format',
        'HLS-Medienstart',
        'VPN',
      ]) {
        expect(
          compare(SmartSelection(url, SmartPreference.unknown), error: error),
          false,
        );
      }
    },
  );

  test('do not compare an alternate source or interrupt a running stream', () {
    final s = SmartSelection(url, SmartPreference.unknown);
    expect(compare(s, source: other), false);
    expect(compare(s, rendered: true), false);
    expect(compare(s, error: 'Netzwerk', beforeMedia: false), false);
    expect(compare(s, error: '', beforeMedia: false), false);
    expect(compare(s, error: 'Netzwerk'), true);
  });

  test(
    'route memory persists only fingerprints and does not confuse sources',
    () {
      final memory = SmartRouteMemory();
      memory.record(url, SmartPreference.vpn, now);
      final raw = memory.encode();
      expect(raw.contains('example.test'), false);
      expect(raw.contains('private'), false);
      final restored = SmartRouteMemory()..restore(raw, now + 1);
      expect(restored.read(url, now + 1), SmartPreference.vpn);
      expect(restored.read(other, now + 1), SmartPreference.unknown);
      expect(
        restored.read(url.replaceAll('private', 'rotated'), now + 1),
        SmartPreference.unknown,
      );
    },
  );

  test('expiry and malformed storage fail back to direct first', () {
    final memory = SmartRouteMemory();
    memory.record(url, SmartPreference.vpn, now);
    memory.record(other, SmartPreference.direct, now);
    expect(
      memory.read(url, now + SmartRouteMemory.vpnTtl),
      SmartPreference.unknown,
    );
    expect(
      memory.read(other, now + SmartRouteMemory.vpnTtl),
      SmartPreference.direct,
    );
    expect(
      memory.read(other, now + SmartRouteMemory.directTtl),
      SmartPreference.unknown,
    );
    memory.restore('{broken', now);
    expect(memory.read(url, now), SmartPreference.unknown);
    memory.restore('{"bad":["vpn",1000000000]}', now);
    expect(memory.read(url, now), SmartPreference.unknown);
  });

  test('no unbounded memory and no persistent raw URL', () {
    final memory = SmartRouteMemory();
    for (var i = 0; i <= SmartRouteMemory.capacity; i++) {
      memory.record('https://example.test/$i', SmartPreference.direct, now);
    }
    expect(memory.read('https://example.test/0', now), SmartPreference.unknown);
    expect(
      memory.read('https://example.test/512', now),
      SmartPreference.direct,
    );
    expect(memory.encode().contains('example.test'), false);
  });

  test('manual mode change discards comparison evidence', () {
    final s = SmartSelection(url, SmartPreference.unknown);
    expect(compare(s), true);
    s.resetComparison();
    expect(s.success(SmartMode.always, url, true), null);
    expect(s.wantsVpn(auto), false);
  });

  test('a new zap resets only its previous resume intent', () {
    final r = TunnelResume();
    expect(r.begin(automatic: true), true);
    r.reset();
    expect(r.pending, false);
    expect(
      r.take(verified: true, foreground: true, stopped: true, busy: false),
      TunnelResumeAction.wait,
    );
    expect(r.begin(automatic: true), true);
    expect(
      r.take(verified: true, foreground: true, stopped: false, busy: false),
      TunnelResumeAction.wait,
    );
    expect(
      r.take(verified: true, foreground: true, stopped: true, busy: false),
      TunnelResumeAction.play,
    );
  });
}

