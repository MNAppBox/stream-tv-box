import '../models/channel_region.dart';
import 'smart_route.dart';

/// Regional catalog selection must never overwrite the German VPN setting.
class CatalogRoutePolicy {
  ChannelRegion region = ChannelRegion.germany;
  SmartMode germanMode = SmartMode.automatic;

  bool get directOnly => !region.germanVpn;
  SmartMode get mode => directOnly ? SmartMode.direct : germanMode;

  bool permits(SmartMode requested) =>
      !directOnly || requested == SmartMode.direct;

  void restore(SmartMode persisted) => germanMode = persisted;

  void choose(SmartMode requested) {
    if (!directOnly) germanMode = requested;
  }
}
