import 'package:flutter_test/flutter_test.dart';
import 'package:stream_box_tv/core/services/sleep_wake_evidence.dart';
import 'package:stream_box_tv/core/services/dual_route_evidence.dart';
import 'sleep_wake_evidence_test.dart' show complete, capture;

Map<String, Object> trace(int start, int duration) => {
  'startMs': start, 'elapsedMs': duration, 'outcome': 'ok',
  'httpStatus': 200, 'truncated': false,
  'events': [
    <String, Object>{'stage': 'callStart', 'atMs': 0},
    <String, Object>{'stage': 'pinnedLookupStart', 'atMs': 1},
    <String, Object>{'stage': 'pinnedLookupEnd', 'atMs': 2},
    <String, Object>{'stage': 'connectStart', 'atMs': 3},
    <String, Object>{'stage': 'tlsStart', 'atMs': 80},
    <String, Object>{'stage': 'tlsEnd', 'atMs': 160},
    <String, Object>{'stage': 'connectEnd', 'atMs': 161},
    <String, Object>{'stage': 'connectionAcquired', 'atMs': 162},
    <String, Object>{'stage': 'requestStart', 'atMs': 163},
    <String, Object>{'stage': 'requestEnd', 'atMs': 164},
    <String, Object>{'stage': 'headersStart', 'atMs': 165},
    <String, Object>{'stage': 'headersEnd', 'atMs': 220},
    <String, Object>{'stage': 'bodyStart', 'atMs': 221},
    <String, Object>{'stage': 'bodyEnd', 'atMs': 225},
    <String, Object>{'stage': 'callEnd', 'atMs': 225},
  ],
};

Map<String, Object> analysis() => {
  'before': trace(10, 500), 'wake': trace(9020, 600),
  'vpnIdleMs': 8510, 'mapHit': true, 'mapLookupUs': 12,
};

Map<String, Object> decodedTrace(Map<String, Object> out) =>
    (out['wakeAnalysis'] as Map<String, Object>)['wake'] as Map<String, Object>;

void main() {
  test('positive result preserves validated trace and derives phases', () {
    final raw = {...complete(), 'wakeAnalysis': analysis()};
    final out = SleepWakeEvidence.decode(raw, 10000)!;
    final wake = decodedTrace(out);
    expect(wake['pinnedLookupMs'], 1);
    expect(wake['tcpBeforeTlsMs'], 77);
    expect(wake['tlsMs'], 80);
    expect(wake['responseHeadersMs'], 56);
    expect(wake['bodyMs'], 4);
    expect(DualRouteEvidence.decode(capture(raw), sleepWake: true).status,
        'sleepWakeCaptured');
  });

  test('failed wake retains timings without verified egress flags', () {
    final positive = complete();
    final a = analysis();
    a['wake'] = <String, Object>{
      'startMs': 9020, 'elapsedMs': 5000, 'outcome': 'socketTimeout',
      'truncated': false,
      'events': [
        <String, Object>{'stage': 'callStart', 'atMs': 0},
        <String, Object>{'stage': 'connectStart', 'atMs': 2},
        <String, Object>{'stage': 'tlsStart', 'atMs': 200},
        <String, Object>{'stage': 'callFailed', 'atMs': 5000},
      ],
    };
    final raw = <String, Object>{
      'status': 'wakeFailed', 'selectedTarget': true,
      'completedDirectCount': 10, 'targetRoute': positive['targetRoute']!,
      'wakeAnalysis': a,
    };
    final out = SleepWakeEvidence.decode(raw, 15000)!;
    expect(out.containsKey('wakeMapHit'), false);
    final wake = decodedTrace(out);
    expect(wake['elapsedMs'], 5000);
    expect(wake['lastObservedStage'], 'tlsStart');
    expect(wake.containsKey('tlsMs'), false);
    expect(SleepWakeEvidence.decode({...raw, 'completedDirectCount': 9}, 15000), isNull);
  });

  test('reject inconsistent timing, unsupported stages and HTTP results', () {
    for (final invalidWake in [
      {...trace(9020, 601)},
      {...trace(9020, 600), 'httpStatus': 401},
      {...trace(9020, 600), 'events': [<String, Object>{'stage': 'rawIp', 'atMs': 0}]},
      {...trace(9020, 600), 'events': [
        <String, Object>{'stage': 'callStart', 'atMs': 5},
        <String, Object>{'stage': 'connectStart', 'atMs': 4},
      ]},
    ]) {
      expect(SleepWakeEvidence.decode({...complete(),
        'wakeAnalysis': {...analysis(), 'wake': invalidWake}}, 10000), isNull);
    }
  });

  test('duplicate or truncated phases are not asserted; unknown fields stripped', () {
    final wake = trace(9020, 600);
    final events = wake['events'] as List;
    (events.first as Map)['address'] = 'private';
    events.insert(5, <String, Object>{'stage': 'tlsStart', 'atMs': 80});
    wake['secret'] = 'private';
    final out = decodedTrace(SleepWakeEvidence.decode({...complete(),
      'wakeAnalysis': {...analysis(), 'wake': wake, 'address': 'private'}}, 10000)!);
    expect(out.containsKey('tlsMs'), false);
    expect(out.containsKey('secret'), false);
    expect(((out['events'] as List).first as Map).containsKey('address'), false);
    wake['truncated'] = true;
    final truncated = decodedTrace(SleepWakeEvidence.decode({...complete(),
      'wakeAnalysis': {...analysis(), 'wake': wake}}, 10000)!);
    expect(truncated.containsKey('pinnedLookupMs'), false);
  });
}
