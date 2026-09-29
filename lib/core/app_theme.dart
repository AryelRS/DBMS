import 'package:flutter/material.dart';
import 'package:shadcn_flutter/shadcn_flutter.dart' as shad;

abstract final class DbmsColors {
  static const background = Color(0xff0b0d10);
  static const surface = Color(0xff111419);
  static const surfaceSecondary = Color(0xff161a20);
  static const surfaceElevated = Color(0xff1b2027);
  static const surfaceGlass = Color(0xe014181e);
  static const border = Color(0x12ffffff);
  static const borderStrong = Color(0x28ffffff);
  static const foreground = Color(0xfff2f4f7);
  static const foregroundSecondary = Color(0xffa6adb8);
  static const foregroundMuted = Color(0xff737b87);
  static const accent = Color(0xff5ea7ff);
  static const accentForeground = Color(0xff0b1728);
  static const success = Color(0xff76baa0);
  static const warning = Color(0xffd5b477);
  static const error = Color(0xffec8b90);
  static const selected = Color(0x1f5ea7ff);
}

abstract final class DbmsSpacing {
  static const xs = 4.0;
  static const sm = 8.0;
  static const md = 16.0;
  static const lg = 24.0;
}

abstract final class DbmsRadius {
  static const small = 6.0;
  static const medium = 8.0;
  static const large = 12.0;
}

abstract final class DbmsTheme {
  static shad.ThemeData shadcn(Brightness brightness) {
    final dark = brightness == Brightness.dark;
    final base = dark
        ? shad.ColorSchemes.darkZinc
        : shad.ColorSchemes.lightZinc;
    return shad.ThemeData(
      radius: .5,
      colorScheme: base.copyWith(
        background: () =>
            dark ? DbmsColors.background : const Color(0xfff5f7fa),
        foreground: () =>
            dark ? DbmsColors.foreground : const Color(0xff17202c),
        card: () => dark ? DbmsColors.surface : Colors.white,
        cardForeground: () =>
            dark ? DbmsColors.foreground : const Color(0xff17202c),
        popover: () => dark ? DbmsColors.surfaceElevated : Colors.white,
        popoverForeground: () =>
            dark ? DbmsColors.foreground : const Color(0xff17202c),
        primary: () => dark ? DbmsColors.accent : const Color(0xff286cba),
        primaryForeground: () =>
            dark ? DbmsColors.accentForeground : Colors.white,
        secondary: () =>
            dark ? DbmsColors.surfaceSecondary : const Color(0xffe9edf3),
        secondaryForeground: () =>
            dark ? DbmsColors.foreground : const Color(0xff17202c),
        muted: () =>
            dark ? DbmsColors.surfaceSecondary : const Color(0xffe9edf3),
        mutedForeground: () =>
            dark ? DbmsColors.foregroundSecondary : const Color(0xff596476),
        accent: () => dark ? DbmsColors.selected : const Color(0xffdfebfb),
        accentForeground: () =>
            dark ? DbmsColors.accent : const Color(0xff286cba),
        destructive: () => dark ? DbmsColors.error : const Color(0xffb33343),
        border: () => dark ? DbmsColors.border : const Color(0xffdce1e8),
        input: () => dark ? DbmsColors.borderStrong : const Color(0xffc6cdd8),
        ring: () => DbmsColors.accent,
      ),
    );
  }

  /// Compatibilidad de los formularios existentes durante la migración.
  /// Los dos sistemas comparten exactamente la misma paleta y jerarquía.
  static ThemeData material(Brightness brightness) {
    final palette = shadcn(brightness).colorScheme;
    final text = TextTheme(
      headlineLarge: TextStyle(
        fontSize: 20,
        fontWeight: FontWeight.w600,
        color: palette.foreground,
      ),
      headlineMedium: TextStyle(
        fontSize: 20,
        fontWeight: FontWeight.w600,
        color: palette.foreground,
      ),
      headlineSmall: TextStyle(
        fontSize: 18,
        fontWeight: FontWeight.w600,
        color: palette.foreground,
      ),
      titleLarge: TextStyle(
        fontSize: 16,
        fontWeight: FontWeight.w600,
        color: palette.foreground,
      ),
      titleMedium: TextStyle(
        fontSize: 14,
        fontWeight: FontWeight.w600,
        color: palette.foreground,
      ),
      titleSmall: TextStyle(
        fontSize: 13,
        fontWeight: FontWeight.w600,
        color: palette.foreground,
      ),
      bodyLarge: TextStyle(
        fontSize: 14,
        height: 1.45,
        color: palette.foreground,
      ),
      bodyMedium: TextStyle(
        fontSize: 14,
        height: 1.4,
        color: palette.foreground,
      ),
      bodySmall: TextStyle(fontSize: 12, color: palette.mutedForeground),
      labelLarge: TextStyle(
        fontSize: 13,
        fontWeight: FontWeight.w500,
        color: palette.foreground,
      ),
      labelMedium: TextStyle(fontSize: 12, color: palette.mutedForeground),
      labelSmall: TextStyle(fontSize: 11, color: palette.mutedForeground),
    );
    final shape = RoundedRectangleBorder(
      borderRadius: BorderRadius.circular(DbmsRadius.medium),
    );
    final button = ButtonStyle(
      minimumSize: const WidgetStatePropertyAll(Size(44, 44)),
      shape: WidgetStatePropertyAll(shape),
      padding: const WidgetStatePropertyAll(
        EdgeInsets.symmetric(horizontal: 14, vertical: 10),
      ),
      textStyle: WidgetStatePropertyAll(text.labelLarge),
    );
    return ThemeData(
      brightness: brightness,
      useMaterial3: false,
      colorScheme:
          ColorScheme.fromSeed(
            seedColor: palette.primary,
            brightness: brightness,
          ).copyWith(
            primary: palette.primary,
            onPrimary: palette.primaryForeground,
            surface: palette.card,
            onSurface: palette.foreground,
            onSurfaceVariant: palette.mutedForeground,
            surfaceContainerHighest: palette.secondary,
            surfaceContainer: palette.secondary,
            outline: palette.input,
            outlineVariant: palette.border,
            error: palette.destructive,
          ),
      scaffoldBackgroundColor: palette.background,
      canvasColor: palette.background,
      dividerColor: palette.border,
      textTheme: text,
      iconTheme: IconThemeData(size: 20, color: palette.mutedForeground),
      appBarTheme: AppBarTheme(
        backgroundColor: palette.card,
        foregroundColor: palette.foreground,
        elevation: 0,
        titleTextStyle: text.headlineSmall,
        toolbarHeight: 56,
      ),
      inputDecorationTheme: InputDecorationTheme(
        filled: true,
        fillColor: palette.background,
        isDense: true,
        contentPadding: const EdgeInsets.symmetric(
          horizontal: 12,
          vertical: 14,
        ),
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(DbmsRadius.small),
        ),
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(DbmsRadius.small),
          borderSide: BorderSide(color: palette.input),
        ),
        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(DbmsRadius.small),
          borderSide: BorderSide(color: palette.primary),
        ),
        labelStyle: text.bodySmall,
        hintStyle: text.bodySmall,
      ),
      cardTheme: CardThemeData(
        color: palette.card,
        elevation: 0,
        margin: EdgeInsets.zero,
        shape: shape.copyWith(side: BorderSide(color: palette.border)),
      ),
      dialogTheme: DialogThemeData(
        backgroundColor: palette.popover,
        elevation: 8,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(DbmsRadius.large),
          side: BorderSide(color: palette.border),
        ),
        titleTextStyle: text.headlineSmall,
        contentTextStyle: text.bodyMedium,
      ),
      bottomSheetTheme: BottomSheetThemeData(
        backgroundColor: palette.popover,
        shape: const RoundedRectangleBorder(
          borderRadius: BorderRadius.vertical(
            top: Radius.circular(DbmsRadius.large),
          ),
        ),
      ),
      popupMenuTheme: PopupMenuThemeData(
        color: palette.popover,
        shape: shape,
        textStyle: text.bodyMedium,
      ),
      filledButtonTheme: FilledButtonThemeData(style: button),
      outlinedButtonTheme: OutlinedButtonThemeData(style: button),
      textButtonTheme: TextButtonThemeData(style: button),
      iconButtonTheme: const IconButtonThemeData(
        style: ButtonStyle(minimumSize: WidgetStatePropertyAll(Size(44, 44))),
      ),
      listTileTheme: ListTileThemeData(
        iconColor: palette.mutedForeground,
        textColor: palette.foreground,
        minVerticalPadding: 10,
      ),
      dividerTheme: DividerThemeData(
        color: palette.border,
        thickness: 1,
        space: 1,
      ),
      tabBarTheme: TabBarThemeData(
        labelColor: palette.primary,
        unselectedLabelColor: palette.mutedForeground,
        labelStyle: text.labelLarge,
        indicatorColor: palette.primary,
      ),
      dataTableTheme: DataTableThemeData(
        headingRowHeight: 40,
        dataRowMinHeight: 40,
        dataRowMaxHeight: 44,
        columnSpacing: 24,
        horizontalMargin: 16,
        headingRowColor: WidgetStatePropertyAll(palette.secondary),
        headingTextStyle: text.titleSmall,
        dataTextStyle: text.bodySmall?.copyWith(color: palette.foreground),
        dividerThickness: .5,
      ),
    );
  }
}
