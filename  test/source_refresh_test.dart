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
}

