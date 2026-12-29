import 'package:flutter/material.dart';

/// Stream Box TV's shared visual contract. All sizes are logical pixels.
class TvDesignTokens {
  TvDesignTokens._();

  static const background = Color(0xFF080B0E);
  static const videoBackground = Color(0xFF000000);
  static const surface = Color(0xFF12181D);
  static const surfaceRaised = Color(0xFF1C252C);
  static const outline = Color(0xFF4A5962);
  static const focus = Color(0xFF66F0DC);
  static const text = Color(0xFFF4F7F9);
  static const secondaryText = Color(0xFFB8C5CC);
  static const success = Color(0xFF75DFA7);
  static const warning = Color(0xFFFFCB74);
  static const error = Color(0xFFFFA4A4);
  static const drawerSurface = Color(0xF212181D);

  static const double radius = 12;
  static const double focusWidth = 2.5;
  static const double rowHeight = 56;
  static const double drawerWidth = 320;
  static const double iconSize = 24;
  static const double titleSize = 28;
  static const double channelSize = 22;
  static const double bodySize = 16;
  static const double captionSize = 14;

  static const screenPadding = EdgeInsetsDirectional.fromSTEB(28, 20, 28, 20);
  static const panelPadding = EdgeInsets.all(16);

  static const focusDuration = Duration(milliseconds: 90);
  static const overlayEnter = Duration(milliseconds: 140);
  static const overlayExit = Duration(milliseconds: 100);
  static const bannerTimeout = Duration(seconds: 5);
  static const enterCurve = Curves.easeOutCubic;
  static const exitCurve = Curves.easeInCubic;

  static const bannerGradient = LinearGradient(
    begin: Alignment.topCenter,
    end: Alignment.bottomCenter,
    colors: [Color(0x00080B0E), Color(0xCC080B0E), Color(0xF2080B0E)],
    stops: [0, 0.45, 1],
  );

  static const colorScheme = ColorScheme.dark(
    primary: focus,
    onPrimary: background,
    secondary: success,
    onSecondary: background,
    surface: surface,
    onSurface: text,
    onSurfaceVariant: secondaryText,
    surfaceContainer: surface,
    surfaceContainerHigh: surfaceRaised,
    outline: outline,
    error: error,
    onError: background,
  );

  // Transparent border keeps dimensions stable when focus changes.
  static BorderSide focusBorder(bool focused, {bool outlined = false}) {
    return BorderSide(
      color: focused ? focus : (outlined ? outline : Colors.transparent),
      width: focusWidth,
    );
  }

  static final _buttonShape = RoundedRectangleBorder(
    borderRadius: BorderRadius.circular(radius),
  );

  static ButtonStyle _buttonStyle({bool outlined = false, bool filled = false}) {
    return ButtonStyle(
      minimumSize: const WidgetStatePropertyAll(Size(44, 40)),
      padding: const WidgetStatePropertyAll(
        EdgeInsets.symmetric(horizontal: 12, vertical: 8),
      ),
      shape: WidgetStatePropertyAll(_buttonShape),
      backgroundColor: filled
          ? WidgetStateProperty.resolveWith<Color?>((states) {
              if (states.contains(WidgetState.disabled)) return null;
              return states.contains(WidgetState.focused)
                  ? surfaceRaised
                  : focus;
            })
          : null,
      foregroundColor: filled
          ? WidgetStateProperty.resolveWith<Color?>((states) {
              if (states.contains(WidgetState.disabled)) return null;
              return states.contains(WidgetState.focused) ? focus : background;
            })
          : null,
      side: WidgetStateProperty.resolveWith((states) {
        final enabled = !states.contains(WidgetState.disabled);
        return focusBorder(
          enabled && states.contains(WidgetState.focused),
          outlined: outlined && enabled,
        );
      }),
      overlayColor: WidgetStateProperty.resolveWith((states) {
        if (states.contains(WidgetState.disabled)) return Colors.transparent;
        if (states.contains(WidgetState.pressed)) return const Color(0x2266F0DC);
        if (states.contains(WidgetState.focused)) return const Color(0x1766F0DC);
        if (states.contains(WidgetState.hovered)) return const Color(0x0F66F0DC);
        return Colors.transparent;
      }),
      animationDuration: focusDuration,
      splashFactory: NoSplash.splashFactory,
    );
  }

  static final ThemeData theme = ThemeData(
    useMaterial3: true,
    colorScheme: colorScheme,
    scaffoldBackgroundColor: background,
    canvasColor: surface,
    cardColor: surface,
    dividerColor: outline,
    focusColor: const Color(0x3366F0DC),
    splashFactory: NoSplash.splashFactory,
    textTheme: const TextTheme(
      displayLarge: TextStyle(fontSize: 44, fontWeight: FontWeight.w700),
      displayMedium: TextStyle(fontSize: 36, fontWeight: FontWeight.w700),
      displaySmall: TextStyle(fontSize: 32, fontWeight: FontWeight.w600),
      headlineLarge: TextStyle(
        fontSize: titleSize,
        fontWeight: FontWeight.w700,
      ),
      headlineMedium: TextStyle(fontSize: 26, fontWeight: FontWeight.w600),
      headlineSmall: TextStyle(
        fontSize: channelSize,
        fontWeight: FontWeight.w600,
      ),
      titleLarge: TextStyle(fontSize: 20, fontWeight: FontWeight.w600),
      titleMedium: TextStyle(fontSize: bodySize, fontWeight: FontWeight.w600),
      titleSmall: TextStyle(fontSize: 14, fontWeight: FontWeight.w600),
      bodyLarge: TextStyle(fontSize: 18),
      bodyMedium: TextStyle(fontSize: bodySize),
      bodySmall: TextStyle(fontSize: captionSize),
      labelLarge: TextStyle(fontSize: bodySize, fontWeight: FontWeight.w600),
      labelMedium: TextStyle(fontSize: 14, fontWeight: FontWeight.w500),
      labelSmall: TextStyle(fontSize: 12, fontWeight: FontWeight.w500),
    ),
    appBarTheme: const AppBarTheme(
      backgroundColor: background,
      foregroundColor: text,
      surfaceTintColor: Colors.transparent,
      elevation: 0,
      scrolledUnderElevation: 0,
    ),
    listTileTheme: const ListTileThemeData(
      textColor: text,
      iconColor: secondaryText,
      selectedColor: focus,
      selectedTileColor: surfaceRaised,
      focusColor: Color(0x3366F0DC),
    ),
    filledButtonTheme: FilledButtonThemeData(
      style: _buttonStyle(filled: true),
    ),
    elevatedButtonTheme: ElevatedButtonThemeData(style: _buttonStyle()),
    outlinedButtonTheme: OutlinedButtonThemeData(
      style: _buttonStyle(outlined: true),
    ),
    textButtonTheme: TextButtonThemeData(style: _buttonStyle()),
    iconButtonTheme: IconButtonThemeData(
      style: _buttonStyle().copyWith(
        shape: const WidgetStatePropertyAll(CircleBorder()),
        padding: const WidgetStatePropertyAll(EdgeInsets.all(8)),
      ),
    ),
    progressIndicatorTheme: const ProgressIndicatorThemeData(
      color: focus,
      linearTrackColor: surfaceRaised,
      circularTrackColor: surfaceRaised,
    ),
    dividerTheme: const DividerThemeData(
      color: outline,
      thickness: 1,
      space: 1,
    ),
  );
}
