import 'package:flutter_test/flutter_test.dart';
import 'package:stream_box_tv/core/services/diagnostic_log.dart';
import 'package:stream_box_tv/core/services/playback_route_pilot.dart';

void main() {
  test('bound playback pilot is off until explicitly enabled', () {
    expect(PlaybackRoutePilot.enabled.value, isFalse);
    addTearDown(() => PlaybackRoutePilot.enabled.value = false);
    PlaybackRoutePilot.enabled.value = true;
    expect(PlaybackRoutePilot.enabled.value, isTrue);
    PlaybackRoutePilot.enabled.value = false;
    expect(PlaybackRoutePilot.enabled.value, isFalse);
  });

  test('native default path and Flutter request are reported separately', () {
    final log = DiagnosticLog(clock: () => 10, capacity: 4);
    log.add(Event.playerOpen, tag: Tag.native,
        data: {Metric.boundPlaybackRequested: 0});
    log.add(Event.boundPlayback, tag: Tag.native,
        data: {Metric.boundPlaybackOutcome: 5});
    log.add(Event.playerOpen, tag: Tag.native,
        data: {Metric.boundPlaybackRequested: 1});
    final report = log.report();
    expect(report, contains('boundPlaybackRequested=0'));
    expect(report, contains('boundPlaybackRequested=1'));
    expect(report, contains('boundPlaybackOutcome=5'));
  });

  test('unbound success does not crowd the critical journal', () {
    final log = DiagnosticLog(clock: () => 10, capacity: 1);
    log.add(Event.boundPlayback, tag: Tag.native,
        data: {Metric.boundPlaybackOutcome: 5});
    log.add(Event.settings);
    expect(log.report(), isNot(contains(' | boundPlayback | ')));
  });

  test('bound route outcome is retained in the critical journal', () {
    final log = DiagnosticLog(clock: () => 10, capacity: 1);
    log.add(
      Event.boundPlayback,
      tag: Tag.native,
      data: {Metric.boundPlaybackOutcome: 2, Metric.vpnEnabled: 1},
    );
    log.add(Event.settings);
    final report = log.report();
    expect(report, contains('boundPlayback=1'));
    expect(report, contains('boundPlaybackOutcome=2'));
    expect(report, contains('Kein Nachweis eines bestimmten Internet-Ausgangs.'));
  });
}
