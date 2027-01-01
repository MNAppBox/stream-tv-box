import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:stream_box_tv/core/services/playback_route_pilot.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('restore only saved consent and save subsequent opt-out', () async {
    expect(PlaybackRoutePilot.enabled.value, isFalse);
    expect(PlaybackRoutePilot.warmDirect.value, isFalse);
    expect(PlaybackRoutePilot.persistent.value, isFalse);
    SharedPreferences.setMockInitialValues({'vpn.playback.pilot.flags.v1': 7});
    await PlaybackRoutePilot.restore();
    expect(PlaybackRoutePilot.enabled.value, isTrue);
    expect(PlaybackRoutePilot.retainTunnel, isTrue);
    PlaybackRoutePilot.persistent.value = false;
    PlaybackRoutePilot.warmDirect.value = false;
    PlaybackRoutePilot.enabled.value = false;
    // Flush the serialized preference writes, not any VPN operation.
    for (var i = 0; i < 5; i++) {
      await Future<void>.delayed(Duration.zero);
    }
    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getInt('vpn.playback.pilot.flags.v1'), 0);
    await PlaybackRoutePilot.restore();
    expect(PlaybackRoutePilot.retainTunnel, isFalse);
  });
}
