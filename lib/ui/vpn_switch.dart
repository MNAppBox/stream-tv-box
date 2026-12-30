import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../core/services/smart_vpn.dart';
import '../core/services/vpn_service.dart';
import 'tv_design_tokens.dart';

String smartModeLabel(SmartMode mode) => switch (mode) {
  SmartMode.automatic => 'Automatisch',
  SmartMode.always => 'Immer VPN',
  SmartMode.direct => 'Ohne VPN',
};

Future<bool> confirmDirect(BuildContext context) async =>
    await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Direkte Verbindung erlauben?'),
        content: const Text(
          'Ihre öffentliche IP-Adresse ist für die Dienste sichtbar. '
          'Einige Sender sind eventuell nicht verfügbar.',
        ),
        actions: [
          TextButton(
            autofocus: true,
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Abbrechen'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Erlauben'),
          ),
        ],
      ),
    ) ==
    true;

class VpnSwitch extends StatelessWidget {
  const VpnSwitch({
    super.key,
    required this.onToggle,
    this.focusNode,
    this.enabled = true,
    this.inPlayer = false,
  });
  final VoidCallback onToggle;
  final FocusNode? focusNode;
  final bool enabled;
  final bool inPlayer;

  @override
  Widget build(BuildContext context) {
    final vpn = VpnService.instance;
    final smart = SmartVpn.instance;
    return ListenableBuilder(
      listenable: Listenable.merge([
        vpn.ready,
        vpn.message,
        smart.mode,
        smart.initialized,
      ]),
      builder: (context, _) {
        final on = vpn.vpnRequested && smart.initialized.value;
        final ready = vpn.ready.value;
        final canToggle = enabled && smart.initialized.value;
        final label = on
            ? (ready ? 'VPN EIN' : 'VPN …')
            : (ready ? 'VPN AUS' : 'VPN AUS …');
        return Semantics(
          toggled: on,
          label: 'VPN · ${smartModeLabel(smart.mode.value)}',
          child: Focus(
            canRequestFocus: false,
            onKeyEvent: (_, event) {
              if (canToggle &&
                  event is KeyDownEvent &&
                  (event.logicalKey == LogicalKeyboardKey.enter ||
                      event.logicalKey == LogicalKeyboardKey.select)) {
                onToggle();
                return KeyEventResult.handled;
              }
              return KeyEventResult.ignored;
            },
            child: FilledButton(
              focusNode: focusNode,
              onPressed: canToggle ? onToggle : null,
              style: inPlayer
                  ? ButtonStyle(
                      backgroundColor: const WidgetStatePropertyAll(
                        TvDesignTokens.surfaceRaised,
                      ),
                      foregroundColor: WidgetStateProperty.resolveWith<Color?>(
                        (states) => states.contains(WidgetState.disabled)
                            ? TvDesignTokens.secondaryText
                            : TvDesignTokens.text,
                      ),
                      side: WidgetStateProperty.resolveWith<BorderSide>(
                        (states) => TvDesignTokens.focusBorder(
                          states.contains(WidgetState.focused),
                        ),
                      ),
                      shape: WidgetStatePropertyAll(
                        RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(8),
                        ),
                      ),
                      padding: const WidgetStatePropertyAll(
                        EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                      ),
                    )
                  : FilledButton.styleFrom(
                      backgroundColor: on
                          ? const Color(0xff087e47)
                          : Colors.grey.shade700,
                      foregroundColor: Colors.white,
                      shape: const StadiumBorder(),
                      padding: const EdgeInsets.symmetric(
                        horizontal: 12,
                        vertical: 8,
                      ),
                    ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (inPlayer) ...[
                    Icon(
                      Icons.circle,
                      size: 10,
                      color: on && ready
                          ? TvDesignTokens.success
                          : on
                              ? TvDesignTokens.warning
                              : TvDesignTokens.secondaryText,
                    ),
                    const SizedBox(width: 8),
                  ],
                  if (!inPlayer && !on) const Icon(Icons.circle, size: 18),
                  if (!inPlayer && !on) const SizedBox(width: 8),
                  Text(label),
                  if (!inPlayer && on) const SizedBox(width: 8),
                  if (!inPlayer && on) const Icon(Icons.circle, size: 18),
                ],
              ),
            ),
          ),
        );
      },
    );
  }
}

/// Re-enable automatic routing without leaving the current channel.
class VpnAutoButton extends StatelessWidget {
  const VpnAutoButton({super.key, required this.onPressed, this.focusNode});
  final VoidCallback? onPressed;
  final FocusNode? focusNode;

  @override
  Widget build(BuildContext context) => ValueListenableBuilder<SmartMode>(
    valueListenable: SmartVpn.instance.mode,
    builder: (context, mode, _) => Focus(
      canRequestFocus: false,
      onKeyEvent: (_, event) {
        if (onPressed != null &&
            event is KeyDownEvent &&
            (event.logicalKey == LogicalKeyboardKey.enter ||
                event.logicalKey == LogicalKeyboardKey.select)) {
          onPressed!();
          return KeyEventResult.handled;
        }
        return KeyEventResult.ignored;
      },
      child: TextButton(
        focusNode: focusNode,
        onPressed: onPressed,
        child: Text(
          mode == SmartMode.automatic ? 'Automatisch ✓' : 'Automatisch',
        ),
      ),
    ),
  );
}
