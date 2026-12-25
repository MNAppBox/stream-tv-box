import 'package:flutter/services.dart' show rootBundle;
import 'package:shared_preferences/shared_preferences.dart';

enum TunnelState {
  disconnected,
  connecting,
  connected,
  error,
}

class WarpService {
  static const String _enabledKey = 'warp_tunnel_enabled';
  static const String _endpointKey = 'warp_endpoint';

  Future<bool> isEnabled() async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getBool(_enabledKey) ?? false;
  }

  Future<String> getEndpoint() async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getString(_endpointKey) ?? 'engage.cloudflareclient.com:2408';
  }

  Future<String> loadConfigTemplate(String assetPath) async {
    return rootBundle.loadString(assetPath);
  }

  Future<TunnelState> setTunnelEnabled(bool enabled) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_enabledKey, enabled);
    return enabled ? TunnelState.connected : TunnelState.disconnected;
  }

  Future<void> saveEndpoint(String endpoint) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_endpointKey, endpoint.trim());
  }
}
