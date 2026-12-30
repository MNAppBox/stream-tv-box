import 'package:flutter_test/flutter_test.dart';
import '../lib/core/models/channel.dart';
import '../lib/core/services/source_refresh.dart';

Channel channel(String url, {String? id = 'station'}) => Channel(
  id: '1', name: 'Station', group: 'DE', url: url, tvgId: id,
);

void main() {
  final old = channel('https://example.com/old.m3u8');
  final fresh = channel('https://example.com/new.m3u8');
  test('accepts unique changed catalog URL on same host', () {
    expect(SourceRefresh.replacement(old, [fresh]), same(fresh));
  });
  test('rejects unchanged or ambiguous URLs', () {
    expect(SourceRefresh.replacement(old, [old]), isNull);
    expect(SourceRefresh.replacement(old, [old, fresh]), isNull);
  });
  test('rejects missing identity and HTTPS downgrade', () {
    expect(SourceRefresh.replacement(channel(old.url, id: null), [fresh]), isNull);
    expect(SourceRefresh.replacement(old, [channel('http://example.com/new.m3u8')]), isNull);
  });
  test('refreshes only explicit access and missing-source failures', () {
    for (final code in [401, 403, 404, 410]) {
      expect(SourceRefresh.accessFailure('HTTP $code'), isTrue);
    }
    for (final error in ['HTTP 429', 'HTTP 503', 'Decoder', 'Netzwerk']) {
      expect(SourceRefresh.accessFailure(error), isFalse);
    }
  });
  test('missing IDs require matching name, group and host', () {
    final anonymous = channel(old.url, id: null);
    final candidate = channel(fresh.url, id: null);
    expect(SourceRefresh.replacement(anonymous, [candidate]), same(candidate));
    expect(SourceRefresh.replacement(anonymous, [candidate, anonymous]), isNull);
    expect(SourceRefresh.replacement(anonymous, [
      channel('https://other.example/new.m3u8', id: null),
    ]), isNull);
  });
  test('memory expires, invalidates on failure and isolates tunnels', () {
    final memory = RefreshedSourceMemory();
    expect(memory.choose(1, old, 0), isNull);
    memory.started(1, old, fresh, 10);
    expect(memory.choose(1, old, 11), same(fresh));
    memory.failed(1, old, fresh, 12);
    expect(memory.choose(1, old, 13), isNull);
    memory.started(1, old, fresh, 20);
    expect(memory.choose(1, old, 120020), isNull);
    memory.started(1, old, fresh, 120021);
    expect(memory.choose(2, old, 120022), isNull);
  });
}
