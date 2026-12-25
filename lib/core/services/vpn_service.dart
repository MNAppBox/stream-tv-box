import 'package:flutter/services.dart';

class VpnService {
  static const _channel = MethodChannel('com.example.stream_box_tv/vpn');
  static const playlistUrl = 'https://iptv-org.github.io/iptv/countries/de.m3u8';

  Future<bool> start() async {
    var config = await rootBundle.loadString('assets/wg/vpn.conf');
    if (!config.contains('[Peer]')) {
      throw Exception('WG_CONFIG is missing from this build');
    }
    // Route only this app through the tunnel.
    config = config.replaceFirst('[Interface]',
        '[Interface]\nIncludedApplications = com.example.stream_box_tv');
    return await _channel.invokeMethod<bool>('start', {'config': config}) ??
        false;
  }

  Future<void> stop() => _channel.invokeMethod('stop');
}