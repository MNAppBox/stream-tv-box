import 'package:flutter_test/flutter_test.dart';
import 'package:stream_box_tv/core/models/channel.dart';
import 'package:stream_box_tv/core/services/live_health.dart';
import 'package:stream_box_tv/core/services/source_failover.dart';

void main() {
  const primary = Channel(id: '1', name: 'RTL Zwei', url: 'https://a.example/live.m3u8', tvgId: 'rtl');
  const backup = Channel(id: '2', name: 'RTL Zwei', url: 'https://b.example/live.m3u8', tvgId: 'rtl');
  late SourceFailover policy;
  setUp(() => policy = SourceFailover());
  Channel? attempt({String error = '', bool rendered = false, LiveAction action = LiveAction.compatibility, Iterable<Channel> catalog = const [backup]}) => policy.take(selected: primary, catalog: catalog, action: action, error: error, rendered: rendered);
  test('one alternate for stalled startup', () {
    expect(attempt(), backup);
    expect(attempt(), isNull);
    policy.reset();
    expect(attempt(), backup);
  });
  test('never switch on access denial', () {
    expect(attempt(error: 'HTTP 403', action: LiveAction.stop), isNull);
    expect(policy.used, isFalse);
  });
  test('never switch after first frame or while waiting', () {
    expect(attempt(rendered: true), isNull);
    expect(attempt(action: LiveAction.wait), isNull);
  });
  test('reject mismatched identity and same host', () {
    const other = Channel(id: '3', name: 'RTL Zwei', url: 'https://b.example/other.m3u8', tvgId: 'other');
    const same = Channel(id: '4', name: 'RTL Zwei', url: 'https://a.example/other.m3u8', tvgId: 'rtl');
    expect(attempt(catalog: [other, same]), isNull);
  });
}

