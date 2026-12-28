import 'package:flutter_test/flutter_test.dart';
import 'package:stream_box_tv/core/services/manifest_attempt.dart';
import 'package:stream_box_tv/core/services/smart_route.dart';

void main() {
  const mode = SmartMode.automatic;
  const source = 'https://example.test/live.m3u8';

  SmartSelection compare({required bool tcp}) {
    final selection = SmartSelection(source, SmartPreference.unknown);
    expect(selection.compare(
      mode: mode,
      source: source,
      vpn: false,
      rendered: false,
      beforeMedia: true,
      error: tcp ? '' : 'HTTP 403',
    ), isTrue);
    selection.noteDirectTcpComparison(tcp);
    return selection;
  }

  bool skip(SmartSelection selection, {
    SmartMode selectedMode = mode,
    String selectedSource = source,
    bool vpn = true,
    bool tcp = true,
  }) => selection.skipDuplicateVpnRetry(
    mode: selectedMode,
    source: selectedSource,
    vpn: vpn,
    tcpFailure: tcp,
  );

  test('both connection failures suppress only duplicate automatic retry', () {
    final selection = compare(tcp: true);
    expect(skip(selection), isTrue);
    expect(skip(selection, vpn: false), isFalse);
    expect(skip(selection, tcp: false), isFalse);
    expect(skip(selection, selectedSource: 'https://other.test/live'), isFalse);
    expect(skip(selection, selectedMode: SmartMode.always), isFalse);
    expect(skip(SmartSelection(source, SmartPreference.vpn)), isFalse);
    selection.resetComparison();
    expect(skip(selection), isFalse);
  });

  test('403 comparison is not TCP evidence and successful playback clears gate', () {
    expect(skip(compare(tcp: false)), isFalse);
    final selection = compare(tcp: true);
    expect(selection.success(mode, source, true), SmartPreference.vpn);
    expect(skip(selection), isFalse);
  });

  test('slow successful, pending, and ambiguous calls are not TCP failure', () {
    final timing = ManifestAttempt();
    timing.observe({
      'httpStage': 3, 'httpResult': 0, 'httpResponses': 0,
      'httpElapsedMs': 4000,
    }, 4000);
    expect(timing.tcpFailureWithoutResponse, isFalse);
    timing.observe({
      'httpStage': 8, 'httpResult': 1, 'httpResponses': 1,
      'httpStatus': 200, 'httpElapsedMs': 4378,
    }, 4378);
    expect(timing.tcpFailureWithoutResponse, isFalse);
    timing.reset();
    timing.observe({
      'httpStage': 3, 'httpResult': 2, 'httpElapsedMs': 4005,
    }, 4005);
    expect(timing.tcpFailureWithoutResponse, isFalse);
    timing.reset();
    timing.observe({
      'httpStage': 3, 'httpResult': 2, 'httpResponses': 0,
      'httpElapsedMs': 4005,
    }, 4005);
    expect(timing.tcpFailureWithoutResponse, isTrue);
    timing.reset();
    expect(timing.tcpFailureWithoutResponse, isFalse);
  });
}
