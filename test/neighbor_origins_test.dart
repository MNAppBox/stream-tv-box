import 'package:flutter_test/flutter_test.dart';
import 'package:stream_box_tv/core/services/neighbor_origins.dart';

void main() {
  test('wraps and strips credentials in query', () {
    expect(neighborOrigins([
      'https://a.example/live',
      'https://b.example/live?token=secret',
      'https://c.example/live',
    ], 0, 'https://a.example/live'), [
      'https://b.example', 'https://c.example',
    ]);
  });
  test('deduplicates and excludes current origin', () {
    expect(neighborOrigins([
      'https://a.example/live', 'https://b.example/live',
    ], 0, 'https://a.example/live'), ['https://b.example']);
    expect(neighborOrigins([
      'https://a.example/live', 'https://a.example/other',
    ], 0, 'https://a.example/live'), isEmpty);
  });
  test('rejects unsafe and invalid neighbors', () {
    expect(neighborOrigins([
      'https://a.example/live', 'http://b.example/live',
      'https://user:pw@c.example/live',
    ], 0, 'https://a.example/live'), isEmpty);
    expect(neighborOrigins([], 0, ''), isEmpty);
  });
}
