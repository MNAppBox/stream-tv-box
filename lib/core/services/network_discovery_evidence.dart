/// Bounded local-only inventory. Rebuilds every field from allowlisted
/// scalars; never forwards platform maps with identifiers or addresses.
class NetworkDiscoveryEvidence {
  static const _failures = {
    'busy', 'error', 'routeChanged', 'tooManyNetworks',
    'deadline', 'cancelled', 'invalid',
  };
  static const _defaultStates = {'vpn', 'direct', 'other', 'none', 'unknown'};

  static Map<String, Object> decode(Object? raw) {
    const invalid = {'status': 'invalid'};
    if (raw is! Map || raw['status'] is! String) return invalid;
    final status = raw['status'] as String;
    if (_failures.contains(status)) return {'status': status};
    if (status != 'ok') return invalid;
    final count = raw['networkCount'];
    final candidates = raw['eligibleCount'];
    final defaultState = raw['defaultState'];
    final defaultListed = raw['defaultListed'];
    final rows = raw['networks'];
    if (count is! int || count < 0 || count > 16 ||
        candidates is! int || candidates < 0 || candidates > count ||
        defaultState is! String || !_defaultStates.contains(defaultState) ||
        defaultListed is! bool || rows is! List || rows.length != count) {
      return invalid;
    }

    var eligible = 0, defaults = 0;
    final clean = <Map<String, Object>>[];
    for (final row in rows) {
      if (row is! Map || row['isDefault'] is! bool ||
          row['capabilities'] is! bool) return invalid;
      final isDefault = row['isDefault'] as bool;
      final available = row['capabilities'] as bool;
      if (isDefault) defaults++;
      final item = <String, Object>{
        'isDefault': isDefault, 'capabilities': available,
      };
      final rejected = <String>[];
      if (!available) {
        rejected.add('capabilitiesUnavailable');
      } else {
        final mask = row['transportMask'];
        final internet = row['internet'];
        final validated = row['validated'];
        final notVpn = row['notVpn'];
        if (mask is! int || mask < 0 || mask > 31 ||
            internet is! bool || validated is! bool || notVpn is! bool) {
          return invalid;
        }
        final transports = <String>[
          if ((mask & 1) != 0) 'wifi',
          if ((mask & 2) != 0) 'ethernet',
          if ((mask & 4) != 0) 'cellular',
          if ((mask & 8) != 0) 'bluetooth',
          if ((mask & 16) != 0) 'vpn',
          if (mask == 0) 'other',
        ];
        item.addAll({
          'transports': transports, 'internet': internet,
          'validated': validated, 'notVpn': notVpn,
        });
        if (!internet) rejected.add('noInternetCapability');
        if (!validated) rejected.add('notValidated');
        if (!notVpn) rejected.add('notVpnCapabilityMissing');
        if ((mask & 16) != 0) rejected.add('vpnTransport');
      }
      if (rejected.isEmpty) eligible++;
      item['eligible'] = rejected.isEmpty;
      item['excludedBy'] = rejected;
      clean.add(item);
    }
    if (eligible != candidates || defaults != (defaultListed ? 1 : 0) ||
        (defaultState == 'none' && defaultListed)) return invalid;
    return {
      'status': 'ok',
      'defaultState': defaultState,
      'defaultListed': defaultListed,
      'networkCount': count,
      'eligibleCount': candidates,
      'selection': eligible == 1 ? 'unique'
          : eligible == 0 ? 'noEligibleNetwork' : 'ambiguous',
      'networks': clean,
    };
  }
}
