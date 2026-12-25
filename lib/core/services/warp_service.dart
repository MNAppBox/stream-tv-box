import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';

enum TunnelState {
  disconnected,
  connecting,
  connected,
  error,
}

class WarpService {
  static const MethodChannel _channel =
      MethodChannel('com.example.stream_box_tv/vpn');

  static const String _enabledKey = 'warp_tunnel_enabled';
  static const String _endpointKey = 'warp_endpoint';
  static const String _remotePlaylistKey = 'german_remote_playlist_url';
  static const String defaultGermanPlaylistUrl =
      'https://iptv-org.github.io/iptv/countries/de.m3u8';

  Future<bool> isEnabled() async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getBool(_enabledKey) ?? false;
  }

  Future<String> getEndpoint() async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getString(_endpointKey) ?? 'engage.cloudflareclient.com:2408';
  }

  Future<String> getPlaylistUrl() async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getString(_remotePlaylistKey) ?? defaultGermanPlaylistUrl;
  }

  Future<void> savePlaylistUrl(String url) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_remotePlaylistKey, url.trim());
  }

  Future<String> loadConfigTemplate(String assetPath) async {
    return rootBundle.loadString(assetPath);
  }

  Future<TunnelState> setTunnelEnabled(bool enabled) async {
    final prefs = await SharedPreferences.getInstance();
    final endpoint = await getEndpoint();

    try {
      final result = await _channel.invokeMethod<bool>(
        enabled ? 'startVpn' : 'stopVpn',
        {'endpoint': endpoint},
      );
      final active = result ?? false;
      await prefs.setBool(_enabledKey, active);
      return active ? TunnelState.connected : TunnelState.disconnected;
    } on MissingPluginException {
      await prefs.setBool(_enabledKey, false);
      return TunnelState.disconnected;
    } on PlatformException {
      await prefs.setBool(_enabledKey, false);
      return TunnelState.error;
    }
  }

  Future<void> saveEndpoint(String endpoint) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_endpointKey, endpoint.trim());
  }
}
