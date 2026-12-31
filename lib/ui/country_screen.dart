import 'package:flutter/material.dart';

import '../core/models/channel_region.dart';
import '../core/services/library.dart';
import '../core/services/smart_vpn.dart';
import '../core/services/vpn_service.dart';
import 'home_screen.dart';
import 'regional_home_screen.dart';
import 'settings_screen.dart';
import 'tv_design_tokens.dart';
import 'vpn_switch.dart';

/// No remote playlists or speculative tunnels are started on this screen.
class CountryScreen extends StatefulWidget {
  const CountryScreen({super.key});

  @override
  State<CountryScreen> createState() => _CountryScreenState();
}

class _CountryScreenState extends State<CountryScreen> {
  final _focus = {
    for (final region in ChannelRegion.values) region: FocusNode(),
  };
  bool _opening = false;

  Future<void> _open(ChannelRegion region) async {
    if (_opening) return;
    _opening = true;
    try {
      final smart = SmartVpn.instance;
      if (!region.germanVpn &&
          VpnService.instance.vpnRequested &&
          !await confirmDirect(context)) {
        return;
      }
      if (!mounted) return;
      if (!smart.enterCatalog(region)) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text(
              'Player oder Diagnose wird beendet. Bitte erneut versuchen.',
            ),
          ),
        );
        return;
      }
      await Library.load(region: region);
      if (!mounted) return;
      final route = MaterialPageRoute<void>(
        builder: (_) => region.germanVpn
            ? const HomeScreen()
            : RegionalHomeScreen(region: region),
      );
      await Navigator.of(context).push(route);
      // Wait until the old route and its listeners have been disposed.
      await route.completed;
    } finally {
      _opening = false;
      if (mounted) _focus[region]?.requestFocus();
    }
  }

  @override
  void dispose() {
    for (final node in _focus.values) {
      node.dispose();
    }
    super.dispose();
  }

  Widget _folder(ChannelRegion region) => Card(
    clipBehavior: Clip.antiAlias,
    child: InkWell(
      autofocus: region == ChannelRegion.germany,
      focusNode: _focus[region],
      focusColor: Colors.blue.shade700,
      onTap: () => _open(region),
      child: Focus(
        canRequestFocus: false,
        descendantsAreFocusable: false,
        child: Padding(
          padding: const EdgeInsets.all(20),
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Text(region.symbol, style: const TextStyle(fontSize: 44)),
              const SizedBox(height: 10),
              Text(
                region.label,
                textAlign: TextAlign.center,
                style: Theme.of(context).textTheme.titleLarge,
              ),
              const SizedBox(height: 6),
              Text(
                region.germanVpn ? 'Deutsche Sender' : 'Direkt · ohne DE-VPN',
                textAlign: TextAlign.center,
                style: Theme.of(context).textTheme.bodySmall,
              ),
            ],
          ),
        ),
      ),
    ),
  );

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(
      title: const Text('Stream Box TV'),
      actions: [
        IconButton(
          tooltip: 'Hilfe & Fehlerbericht',
          icon: const Icon(Icons.bug_report_outlined),
          onPressed: () {
            if (_opening) return;
            Navigator.of(context).push(
              MaterialPageRoute<void>(
                builder: (_) => const ErrorReportScreen(),
              ),
            );
          },
        ),
      ],
    ),
    body: SafeArea(
      child: LayoutBuilder(
        builder: (context, constraints) {
          final wide = constraints.maxWidth >= 630;
          return GridView.builder(
            padding: TvDesignTokens.screenPadding,
            gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
              crossAxisCount: wide ? 3 : 1,
              mainAxisSpacing: 12,
              crossAxisSpacing: 12,
              mainAxisExtent: 176,
            ),
            itemCount: ChannelRegion.values.length,
            itemBuilder: (_, index) => _folder(ChannelRegion.values[index]),
          );
        },
      ),
    ),
  );
}
