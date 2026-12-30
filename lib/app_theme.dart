import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'flagship_ui.dart';

ThemeData aliyaTheme() {
  final colors = const ColorScheme.dark(
    primary: cleanWhite,
    onPrimary: obsidian,
    primaryContainer: selectedSurface,
    onPrimaryContainer: ink,
    secondary: secondaryInk,
    onSecondary: obsidian,
    secondaryContainer: selectedSurface,
    onSecondaryContainer: ink,
    surface: obsidian,
    onSurface: ink,
    onSurfaceVariant: secondaryInk,
    surfaceContainerLowest: obsidian,
    surfaceContainerLow: surfaceOne,
    surfaceContainer: surfaceOne,
    surfaceContainerHigh: surfaceTwo,
    surfaceContainerHighest: selectedSurface,
    outline: Color(0x30FFFFFF),
    outlineVariant: fineLine,
    error: Color(0xFFE2AAA8),
    errorContainer: surfaceTwo,
    onErrorContainer: ink,
  );
  final rounded = RoundedRectangleBorder(
    borderRadius: BorderRadius.circular(16),
    side: const BorderSide(color: fineLine),
  );
  final inputBorder = OutlineInputBorder(
    borderRadius: BorderRadius.circular(16),
    borderSide: const BorderSide(color: fineLine),
  );
  final theme = ThemeData(
    useMaterial3: true,
    colorScheme: colors,
    fontFamily: 'Inter',
    fontFamilyFallback: const ['PingFang SC', 'Noto Sans SC', 'sans-serif'],
  );
  return theme.copyWith(
    scaffoldBackgroundColor: obsidian,
    textTheme: theme.textTheme
        .apply(bodyColor: ink, displayColor: ink)
        .copyWith(
          bodyLarge: theme.textTheme.bodyLarge!.copyWith(
            fontSize: 15.5,
            height: 1.7,
            color: ink,
          ),
          bodyMedium: theme.textTheme.bodyMedium!.copyWith(
            fontSize: 15.5,
            height: 1.7,
            color: ink,
          ),
        ),
    appBarTheme: const AppBarTheme(
      backgroundColor: obsidian,
      foregroundColor: ink,
      surfaceTintColor: Colors.transparent,
      elevation: 0,
      scrolledUnderElevation: 0,
      toolbarHeight: 52,
      systemOverlayStyle: SystemUiOverlayStyle.light,
      titleTextStyle: TextStyle(
        fontFamily: 'Inter',
        fontFamilyFallback: ['Noto Sans SC', 'sans-serif'],
        color: ink,
        fontSize: 15,
        fontWeight: FontWeight.w500,
        letterSpacing: -.3,
      ),
    ),
    iconTheme: const IconThemeData(size: 19, color: secondaryInk),
    iconButtonTheme: IconButtonThemeData(
      style: IconButton.styleFrom(
        foregroundColor: secondaryInk,
        minimumSize: const Size(44, 44),
        overlayColor: cleanWhite,
      ),
    ),
    filledButtonTheme: FilledButtonThemeData(
      style: FilledButton.styleFrom(
        backgroundColor: cleanWhite,
        foregroundColor: obsidian,
      ),
    ),
    dividerTheme: const DividerThemeData(color: fineLine, thickness: 1),
    chipTheme: ChipThemeData(
      backgroundColor: surfaceOne,
      selectedColor: selectedSurface,
      side: const BorderSide(color: fineLine),
      shape: const StadiumBorder(),
      labelStyle: const TextStyle(fontSize: 12, color: secondaryInk),
    ),
    inputDecorationTheme: InputDecorationTheme(
      filled: true,
      fillColor: surfaceOne,
      hintStyle: const TextStyle(color: mutedInk),
      border: inputBorder,
      enabledBorder: inputBorder,
      focusedBorder: inputBorder.copyWith(
        borderSide: const BorderSide(color: Color(0x38FFFFFF)),
      ),
    ),
    dialogTheme: DialogThemeData(
      backgroundColor: surfaceOne,
      surfaceTintColor: Colors.transparent,
      shape: rounded,
    ),
    bottomSheetTheme: BottomSheetThemeData(
      backgroundColor: surfaceOne,
      surfaceTintColor: Colors.transparent,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(24),
        side: const BorderSide(color: fineLine),
      ),
    ),
    popupMenuTheme: PopupMenuThemeData(
      color: surfaceTwo,
      surfaceTintColor: Colors.transparent,
      shape: rounded,
    ),
    drawerTheme: const DrawerThemeData(
      backgroundColor: Colors.transparent,
      surfaceTintColor: Colors.transparent,
      elevation: 0,
    ),
    snackBarTheme: const SnackBarThemeData(
      backgroundColor: surfaceTwo,
      contentTextStyle: TextStyle(color: ink),
      behavior: SnackBarBehavior.floating,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.all(Radius.circular(10)),
        side: BorderSide(color: fineLine),
      ),
    ),
    progressIndicatorTheme: const ProgressIndicatorThemeData(color: ice),
  );
}
