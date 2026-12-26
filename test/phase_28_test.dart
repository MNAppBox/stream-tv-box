import 'package:flutter_test/flutter_test.dart';
import 'package:stream_box_tv/core/models/channel.dart';
import 'package:stream_box_tv/core/services/playlist_cache.dart';
import 'package:stream_box_tv/core/services/source_failover.dart';
import 'package:stream_box_tv/core/services/stream_speed.dart';
import 'package:stream_box_tv/core/services/start_diagnostics.dart';

void main() {
  const body = '#EXTM3U\n#EXTINF:-1,Demo\nhttps://a.example/live.m3u8';
  const raw = '10\n$body';

  test('fresh playlist is usable for ordinary load and preview', () {
    final cache = PlaylistCache.read(raw, 3600009);
    expect(cache?.body, body);
    expect(cache?.stale, false);
    expect(PlaylistCache.read(raw, 10, preview: true)?.stale, false);
  });

  test('stale preview is bounded to 24 hours, normal cache to one hour', () {
    expect(PlaylistCache.read(raw, 3600010), null);
    expect(PlaylistCache.read(raw, 3600010, preview: true)?.stale, true);
    expect(PlaylistCache.read(raw, 86400009, preview: true)?.body, body);
    expect(PlaylistCache.read(raw, 86400010, preview: true), null);
  });

  test('bad cache or future timestamp cannot become a preview', () {
    for (final value in <String?>[
      null,
      '',
      'bad',
      'bad\n$body',
      '10\n<html>',
      '-1\n$body',
    ]) {
      expect(PlaylistCache.read(value, 20, preview: true), null);
    }
    expect(PlaylistCache.read(raw, 9, preview: true), null);
  });

  const primary = Channel(
    id: 'a',
    name: 'Demo',
    tvgId: 'demo.de',
    url: 'https://a.example/live.m3u8',
  );
  const backup = Channel(
    id: 'b',
    name: 'Demo',
    tvgId: 'demo.de',
    url: 'https://b.example/live.m3u8',
  );
  const other = Channel(
    id: 'c',
    name: 'Demo',
    tvgId: 'other.de',
    url: 'https://b.example/live.m3u8',
  );

  test('only a quick actual alternate start after recovery is learned', () {
    final h = SourceHistory();
    h.started(1, primary, backup, 10, 1200, recovered: false);
    expect(h.choose(1, primary, [backup], 11), null);
    h.started(1, primary, backup, 12, 4501, recovered: true);
    expect(h.choose(1, primary, [backup], 13), null);
    h.started(1, primary, backup, 14, 4500, recovered: true);
    expect(h.choose(1, primary, [backup], 15), backup);
  });

  test('learned alternate must exist in the exact current catalog', () {
    final h = SourceHistory();
    h.started(1, primary, backup, 10, 1800, recovered: true);
    expect(h.choose(1, primary, [other], 11), null);
    expect(h.choose(1, primary, [backup], 12), null);
  });

  test('a different tunnel or expired preference clears learning', () {
    final h = SourceHistory();
    h.started(1, primary, backup, 10, 1800, recovered: true);
    expect(h.choose(1, primary, [backup], 600009), backup);
    expect(h.choose(1, primary, [backup], 600010), null);
    h.started(1, primary, backup, 600011, 1500, recovered: true);
    expect(h.choose(2, primary, [backup], 600012), null);
    expect(h.choose(1, primary, [backup], 600013), null);
  });

  test('failed or newly slow alternate is forgotten', () {
    final h = SourceHistory();
    h.started(1, primary, backup, 10, 1500, recovered: true);
    h.failed(1, primary, backup, 11);
    expect(h.choose(1, primary, [backup], 12), null);
    h.started(1, primary, backup, 13, 1500, recovered: true);
    h.started(1, primary, backup, 14, 5000, recovered: true);
    expect(h.choose(1, primary, [backup], 15), null);
    h.started(1, primary, backup, 16, 1500, recovered: true);
    h.started(1, primary, primary, 17, 1000, recovered: false);
    expect(h.choose(1, primary, [backup], 18), null);
  });

  test('ambiguous IDs and redirects to same host are not learned', () {
    final h = SourceHistory();
    const p = Channel(
      id: '1',
      name: 'Demo',
      url: 'https://a.example/live.m3u8',
    );
    const b = Channel(
      id: '2',
      name: 'Demo',
      url: 'https://b.example/live.m3u8',
    );
    h.started(1, p, b, 10, 500, recovered: true);
    expect(h.choose(1, p, [b], 11), null);
    h.started(1, primary, other, 12, 500, recovered: true);
    expect(h.choose(1, primary, [other], 13), null);
  });

  test('source history evicts the oldest entry at 64', () {
    final h = SourceHistory();
    final selected = <Channel>[];
    final alternatives = <Channel>[];
    for (var i = 0; i < 65; i++) {
      final a = Channel(
        id: 'a$i',
        name: 'Demo $i',
        tvgId: 'demo$i',
        url: 'https://a.example/$i.m3u8',
      );
      final b = Channel(
        id: 'b$i',
        name: 'Demo $i',
        tvgId: 'demo$i',
        url: 'https://b.example/$i.m3u8',
      );
      selected.add(a);
      alternatives.add(b);
      h.started(1, a, b, i, 1000, recovered: true);
    }
    expect(h.choose(1, selected.first, alternatives, 66), null);
    expect(h.choose(1, selected.last, alternatives, 66), alternatives.last);
  });

  test('full verified connection time outranks handshake within same tier', () {
    const a = 'DE220 / 443', b = 'DE20 / 443';
    final memory = RouteMemory()
      ..verified(a, 10)
      ..connectedIn(a, 1000, 10)
      ..connectedIn(b, 2000, 10)
      ..readyIn(a, 4500, 10)
      ..readyIn(b, 2300, 10);
    final restored = RouteMemory()..restore(memory.encode());
    expect(restored.connectionOrder([a, b], null, 11).first, b);
    restored.recordLive(a, 8, 12);
    expect(restored.connectionOrder([a, b], null, 13).first, a);
  });

  test('complete timing is never compared against old handshake only', () {
    const a = 'DE220 / 443', b = 'DE20 / 443';
    final memory = RouteMemory()
      ..verified(a, 10)
      ..connectedIn(a, 2000, 10)
      ..connectedIn(b, 500, 10)
      ..readyIn(a, 4000, 10);
    expect(memory.connectionOrder([a, b], null, 11).first, a);
    memory.fail(a, 12);
    expect(memory.connectionOrder([a, b], null, 13).first, b);
  });

  test('startup diagnostic identifies longest observed interval', () {
    String phase(int setup, int list, int media, int frame, int total) =>
        StartDiagnostics.phase(
          setup: setup,
          manifest: list,
          media: media,
          frame: frame,
          total: total,
        );
    expect(phase(100, 3100, 3300, 3800, 4000), contains('HLS-Liste'));
    expect(phase(100, 200, 300, 3300, 3500), contains('Abruf / Decoder'));
    expect(phase(100, 200, 300, 800, 9000), contains('Neuversuche'));
    expect(phase(100, 200, 300, 800, 1000), 'Schneller Start');
    expect(phase(200, 100, 300, 800, 1000), 'Startphasen unvollständig');
    expect(phase(100, -1, -1, -1, 1000), 'Warte auf HLS-Liste');
  });
}
