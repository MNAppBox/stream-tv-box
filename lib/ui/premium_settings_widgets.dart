import 'package:flutter/material.dart';

import 'catalog_ui.dart';
import 'tv_design_tokens.dart';

/// A section of settings without its own focus scope or scroll controller.
class PremiumSettingsSection extends StatelessWidget {
  const PremiumSettingsSection({
    super.key,
    required this.title,
    required this.children,
  });

  final String title;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    final tv = CatalogLayout.of(context);
    return Padding(
      padding: const EdgeInsets.only(bottom: 16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsetsDirectional.fromSTEB(4, 4, 4, 8),
            child: Semantics(
              header: true,
              child: Text(title, style: TextStyle(
                fontSize: tv ? 19 : 17,
                color: TvDesignTokens.secondaryText,
                fontWeight: FontWeight.w700,
              )),
            ),
          ),
          for (final child in children)
            Padding(padding: const EdgeInsets.only(bottom: 7), child: child),
        ],
      ),
    );
  }
}

/// One remote focus target per action. A toggle is represented by its
/// authoritative value; selecting the card invokes the caller's callback.
class PremiumSettingsAction extends StatelessWidget {
  const PremiumSettingsAction({
    super.key,
    required this.title,
    required this.subtitle,
    required this.icon,
    required this.onTap,
    this.autofocus = false,
    this.focusNode,
    this.selected = false,
    this.toggle,
  });

  final String title, subtitle;
  final IconData icon;
  final VoidCallback? onTap;
  final bool autofocus, selected;
  final bool? toggle;
  final FocusNode? focusNode;

  @override
  Widget build(BuildContext context) {
    final tv = CatalogLayout.of(context);
    final scale = tv ? CatalogLayout.tvScale(context) : 1.0;
    final enabled = onTap != null;
    final rtl = Directionality.of(context) == TextDirection.rtl;
    final accent = enabled && (selected || toggle == true)
        ? TvDesignTokens.focus : TvDesignTokens.secondaryText;
    return Semantics(
      selected: selected ? true : null,
      toggled: toggle,
      child: CatalogFocusCard(
        autofocus: autofocus,
        focusNode: focusNode,
        selected: selected,
        onTap: onTap,
        child: Padding(
          padding: EdgeInsets.symmetric(horizontal: 12 * scale, vertical: 11 * scale),
          child: Row(
            children: [
              Container(
                width: 36 * scale,
                height: 36 * scale,
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  color: const Color(0xFF22333A),
                  borderRadius: BorderRadius.circular(9),
                ),
                child: Icon(icon, size: 20 * scale, color: accent),
              ),
              SizedBox(width: 11 * scale),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(title, style: TextStyle(
                      color: enabled ? TvDesignTokens.text : TvDesignTokens.secondaryText,
                      fontWeight: FontWeight.w700,
                      fontSize: (tv ? 16 : 15) * scale,
                    )),
                    const SizedBox(height: 4),
                    Text(subtitle, style: TextStyle(
                      color: TvDesignTokens.secondaryText,
                      fontSize: 13 * scale,
                    )),
                  ],
                ),
              ),
              SizedBox(width: 9 * scale),
              if (toggle != null)
                Icon(toggle! ? Icons.toggle_on : Icons.toggle_off,
                  size: 34 * scale, color: accent)
              else if (selected)
                Icon(Icons.check_circle, size: 23 * scale, color: accent)
              else
                Icon(rtl ? Icons.chevron_left : Icons.chevron_right,
                  size: 23 * scale, color: accent),
            ],
          ),
        ),
      ),
    );
  }
}
