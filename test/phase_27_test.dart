import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:stream_box_tv/core/services/epg_parser.dart';
import 'package:stream_box_tv/core/services/live_health.dart';
import 'package:stream_box_tv/core/services/stream_speed.dart';
import 'package:stream_box_tv/core/services/vpn_network.dart';

Future<String?> failure(Future<void> Function() run) async {
  try {
    await run();
    return null;
  } on VpnFailure catch (e) {
    return e.detail;
  }
}

void main() {
  test('periodic geo check retries a transient service failure once', () async {
    var calls = 0;
    await GeoRecheck.run(
      () async {
        if (++calls == 1) {
          throw const VpnFailure('HTTP 429');
        }
      },
      stillCurrent: () => true,
      delay: Duration.zero,
    );
    expect(calls, 2);
  });

  test('foreign location and TLS error are not retried', () async {
    for (final reason in ['Standort PL statt DE', 'TLS-Fehler']) {
      var calls = 0;
      final error = await failure(
        () => GeoRecheck.run(
          () async {
            calls++;
            throw VpnFailure(reason);
          },
          stillCurrent: () => true,
          delay: Duration.zero,
        ),
      );
      expect(error, reason);
      expect(calls, 1);
    }
  });

  test('second geo failure terminates immediately', () async {
    var calls = 0;
    final error = await failure(
      () => GeoRecheck.run(
        () async {
          calls++;
          throw const VpnFailure('Zeitüberschreitung', transient: true);
        },
        stillCurrent: () => true,
        delay: Duration.zero,
      ),
    );
    expect(error, 'Zeitüberschreitung');
    expect(calls, 2);
  });

  test('tunnel loss rejects pending positive result', () async {
    var connected = true;
    final pending = Completer<void>();
    final checked = failure(
      () => GeoRecheck.run(() => pending.future, stillCurrent: () => connected),
    );
    connected = false;
    pending.complete();
    expect(await checked, 'Tunnel getrennt');
  });

  test('tunnel loss prevents second lookup', () async {
    var connected = true;
    var calls = 0;
    final error = await failure(
      () => GeoRecheck.run(
        () async {
          calls++;
          connected = false;
          throw const VpnFailure('timeout', transient: true);
        },
        stillCurrent: () => connected,
        delay: Duration.zero,
      ),
    );
    expect(error, 'Tunnel getrennt');
    expect(calls, 1);
  });

  test('legacy preference is scoped by source and tunnel and expires', () {
    final memory = ChannelModeMemory<AlternateMode>();
    memory.write(1, 'a', 100, AlternateMode.low);
    expect(memory.read(1, 'a', 101), AlternateMode.low);
    expect(memory.read(1, 'b', 101), null);
    expect(memory.read(1, 'a', 600099), AlternateMode.low);
    expect(memory.read(1, 'a', 600100), null);
    memory.write(1, 'a', 600101, AlternateMode.normal);
    expect(memory.read(2, 'a', 600102), null);
    expect(memory.read(1, 'a', 600103), null);
  });

  test('failed alternate forgets only its own preference', () {
    final memory = ChannelModeMemory<AlternateMode>();
    memory.write(1, 'a', 1, AlternateMode.low);
    memory.write(1, 'b', 2, AlternateMode.normal);
    memory.remove(1, 'a');
    expect(memory.read(1, 'a', 3), null);
    expect(memory.read(1, 'b', 3), AlternateMode.normal);
  });

  test('a foreign result on the second geo check still rejects', () async {
    var calls = 0;
    final result = await failure(
      () => GeoRecheck.run(
        () async {
          if (++calls == 1) {
            throw const VpnFailure('timeout', transient: true);
          }
          throw const VpnFailure('Standort PL statt DE');
        },
        stillCurrent: () => true,
        delay: Duration.zero,
      ),
    );
    expect(result, 'Standort PL statt DE');
    expect(calls, 2);
  });

  test('engine preference bounded to 24 and most recent write wins', () {
    final memory = ChannelModeMemory<bool>();
    for (var i = 0; i < 24; i++) {
      memory.write(1, '$i', i, true);
    }
    memory.write(1, '0', 24, true);
    memory.write(1, '24', 25, true);
    expect(memory.read(1, '0', 26), true);
    expect(memory.read(1, '1', 26), null);
    expect(memory.read(1, '24', 26), true);
  });

  test('track probe shares only successful modes across player instances', () {
    final memory = ChannelModeMemory<bool>();
    final a = TrackProbe(memory);
    final b = TrackProbe(memory);
    a.select(1, 'x', 0);
    expect(
      a.start(
        error: '',
        rendered: false,
        segments: 3,
        sinceMediaMs: 4000,
        buffer: 0,
        busy: false,
      ),
      true,
    );
    b.select(1, 'x', 1);
    expect(b.active, false);
    a.remember(1, 'x', 2);
    b.select(1, 'x', 3);
    expect(b.active, true);
    expect(b.recovering, false);
    b.select(2, 'x', 4);
    expect(b.active, false);
  });

  test(
    'route estimates adapt down faster than up and retain storage format',
    () {
      const route = 'DE220 / 443';
      final memory = RouteMemory();
      expect(memory.recordLive(route, 10, 0), true);
      expect(memory.recordLive(route, 2, 60000), true);
      expect(memory.live(route, 60000)!.toStringAsFixed(1), '4.8');
      memory.recordLive(route, 10, 120000);
      expect(memory.live(route, 120000)!.toStringAsFixed(2), '6.62');
      final restored = RouteMemory()..restore(memory.encode());
      expect(restored.live(route, 120001), memory.live(route, 120001));
      restored.recordLive(route, 3, 1020001);
      expect(restored.live(route, 1020001), 3.0);
    },
  );

  test('EPG parses a large guide incrementally and resolves entities', () async {
    final now = DateTime.utc(2026, 12, 26, 12);
    final xml = StringBuffer(
      '<tv><channel id="station.de"><display-name>Station</display-name></channel>',
    );
    for (var i = 0; i < 18000; i++) {
      xml.write(
        '<programme channel="station.de" start="20261225000000 +0000" stop="20261225010000 +0000"><title>Old $i</title></programme>',
      );
    }
    xml.write(
      '<programme channel="station.de" start="20261226120000 +0000" stop="20261226130000 +0000"><title>Now &amp; Next</title></programme></tv>',
    );
    final bytes = Uint8List.fromList(gzip.encode(utf8.encode(xml.toString())));
    final result = await parseEpg(bytes, now: now);
    expect(result['station']!.length, 1);
    expect(result['station']!.first.title, 'Now & Next');
    expect(result['station']!.first.start, now);
  });
}
