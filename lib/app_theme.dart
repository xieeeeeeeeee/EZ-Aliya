import 'package:flutter/material.dart';

/// Paper surfaces and a restrained rose accent shared by both appearances.
ThemeData aliyaTheme(Brightness brightness) {
  final dark = brightness == Brightness.dark;
  final scheme =
      ColorScheme.fromSeed(
        seedColor: const Color(0xFFAD4268),
        brightness: brightness,
      ).copyWith(
        primary: dark ? const Color(0xFFF0A5BD) : const Color(0xFFAD4268),
        onPrimary: dark ? const Color(0xFF48192A) : Colors.white,
        primaryContainer: dark
            ? const Color(0xFF482733)
            : const Color(0xFFFBEAF0),
        onPrimaryContainer: dark
            ? const Color(0xFFFFD8E5)
            : const Color(0xFF70223F),
        surface: dark ? const Color(0xFF171719) : Colors.white,
        onSurface: dark ? const Color(0xFFEDEDEF) : const Color(0xFF232428),
        onSurfaceVariant: dark
            ? const Color(0xFFB7B5BC)
            : const Color(0xFF68686F),
        surfaceContainerLow: dark
            ? const Color(0xFF202023)
            : const Color(0xFFF7F7F8),
        surfaceContainerHighest: dark
            ? const Color(0xFF2C2C30)
            : const Color(0xFFF1F2F4),
        outlineVariant: dark
            ? const Color(0xFF39393E)
            : const Color(0xFFE8E8EC),
      );
  return ThemeData(
    useMaterial3: true,
    brightness: brightness,
    colorScheme: scheme,
    scaffoldBackgroundColor: scheme.surface,
    textTheme: ThemeData(brightness: brightness).textTheme
        .apply(bodyColor: scheme.onSurface, displayColor: scheme.onSurface)
        .copyWith(
          bodyLarge: TextStyle(
            fontSize: 16,
            height: 1.6,
            color: scheme.onSurface,
          ),
          bodyMedium: TextStyle(
            fontSize: 16,
            height: 1.6,
            color: scheme.onSurface,
          ),
        ),
    appBarTheme: AppBarTheme(
      backgroundColor: scheme.surface,
      foregroundColor: scheme.onSurface,
      elevation: 0,
      scrolledUnderElevation: 0,
      centerTitle: false,
      titleSpacing: 0,
    ),
    iconButtonTheme: IconButtonThemeData(
      style: IconButton.styleFrom(
        minimumSize: const Size(48, 48),
        tapTargetSize: MaterialTapTargetSize.padded,
      ),
    ),
    textButtonTheme: TextButtonThemeData(
      style: TextButton.styleFrom(minimumSize: const Size(48, 48)),
    ),
    filledButtonTheme: FilledButtonThemeData(
      style: FilledButton.styleFrom(minimumSize: const Size(48, 48)),
    ),
    outlinedButtonTheme: OutlinedButtonThemeData(
      style: OutlinedButton.styleFrom(minimumSize: const Size(48, 48)),
    ),
    chipTheme: ChipThemeData(
      backgroundColor: scheme.surfaceContainerLow,
      selectedColor: scheme.primaryContainer,
      side: BorderSide.none,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
    ),
    inputDecorationTheme: InputDecorationTheme(
      filled: true,
      fillColor: scheme.surfaceContainerLow,
      border: OutlineInputBorder(
        borderRadius: BorderRadius.circular(16),
        borderSide: BorderSide(color: scheme.outlineVariant),
      ),
      enabledBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(16),
        borderSide: BorderSide(color: scheme.outlineVariant),
      ),
      focusedBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(16),
        borderSide: BorderSide(color: scheme.primary),
      ),
    ),
    drawerTheme: DrawerThemeData(backgroundColor: scheme.surface),
    dividerTheme: DividerThemeData(color: scheme.outlineVariant, thickness: 1),
  );
}
