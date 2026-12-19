import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

/// GymPulse's shared palette. Modern, high-performance athletic styling.
const gymAccent = Color(0xFF002B73); // Modern Electric Indigo / Cobalt
const gymNight = Color(0xFF0B0F17); // Obsidian graphite
const gymDeepNavy = Color(0xFF0C2F7C); // Deep Navy brand background/accent
const gymCanvas = Colors.white;
const gymNavAccent = Color(0xFF4986FF);
const gymAmber = Color(0xFFD97706); // Refined Amber
const gymOrange = Color(0xFFEA580C); // Athletic Coral
const gymOrangeSoft = Color(0xFFFFF7ED);
const gymLime = Color(0xFF10B981); // Refined Emerald Mint (no neon slop)
const gymLimeSoft = Color(0xFFECFDF5);
const gymSky = Color(0xFF0284C7); // Clean Azure
const memberBlue = gymAccent;
const memberNavy = Color(0xFF0F172A);
const memberMint = Color(0xFF10B981);
const cardC = Color(0xFFB2A1FF);

SystemUiOverlayStyle gymPulseOverlayStyle(Brightness brightness) {
  final dark = brightness == Brightness.dark;
  return (dark ? SystemUiOverlayStyle.light : SystemUiOverlayStyle.dark)
      .copyWith(
        statusBarColor: Colors.transparent,
        statusBarIconBrightness: dark ? Brightness.light : Brightness.dark,
        statusBarBrightness: dark ? Brightness.dark : Brightness.light,
        systemNavigationBarColor: Colors.transparent,
        systemNavigationBarIconBrightness: dark
            ? Brightness.light
            : Brightness.dark,
      );
}

ThemeData buildTheme(Brightness brightness) {
  final dark = brightness == Brightness.dark;
  const primaryAccent = gymAccent;
  const violet = gymAccent;
  const secondaryAccent = gymLime;
  final scheme =
      ColorScheme.fromSeed(
        seedColor: primaryAccent,
        brightness: brightness,
        surface: dark ? const Color(0xFF0B0F17) : Colors.white,
      ).copyWith(
        primary: primaryAccent,
        onPrimary: Colors.white,
        primaryContainer: dark
            ? const Color(0xFF1E1B4B)
            : const Color(0xFFEEF2FF),
        onPrimaryContainer: dark
            ? const Color(0xFFE0E7FF)
            : const Color(0xFF312E81),
        secondary: secondaryAccent,
        onSecondary: Colors.white,
        secondaryContainer: dark ? const Color(0xFF064E3B) : gymLimeSoft,
        onSecondaryContainer: dark
            ? const Color(0xFFD1FAE5)
            : const Color(0xFF065F46),
        tertiary: gymOrange,
        tertiaryContainer: dark ? const Color(0xFF431407) : gymOrangeSoft,
        onTertiaryContainer: dark
            ? const Color(0xFFFFEDD5)
            : const Color(0xFF9A3412),
        surface: dark ? const Color(0xFF0B0F17) : Colors.white,
        surfaceContainerLowest: dark ? const Color(0xFF070A0F) : Colors.white,
        surfaceContainerLow: dark
            ? const Color(0xFF0F172A)
            : const Color(0xFFF8FAFC),
        surfaceContainer: dark
            ? const Color(0xFF131823)
            : const Color(0xFFF1F5F9),
        surfaceContainerHighest: dark
            ? const Color(0xFF1E293B)
            : const Color(0xFFE2E8F0),
        outline: dark ? const Color(0xFF263345) : const Color(0xFFE2E8F0),
        outlineVariant: dark
            ? const Color(0xFF1A2332)
            : const Color(0xFFF1F5F9),
        onSurface: dark ? const Color(0xFFF8FAFC) : const Color(0xFF0B0F17),
        onSurfaceVariant: dark
            ? const Color(0xFF94A3B8)
            : const Color(0xFF64748B),
      );

  final baseText = Typography.material2021().black;
  return ThemeData(
    useMaterial3: true,
    colorScheme: scheme,
    brightness: brightness,
    pageTransitionsTheme: const PageTransitionsTheme(
      builders: {TargetPlatform.android: FadeUpwardsPageTransitionsBuilder()},
    ),
    scaffoldBackgroundColor: dark ? scheme.surface : Colors.white,
    appBarTheme: AppBarTheme(
      backgroundColor: dark ? const Color(0xFF0B0F17) : Colors.white,
      foregroundColor: dark ? Colors.white : gymNight,
      iconTheme: IconThemeData(color: dark ? Colors.white : gymNight),
      actionsIconTheme: IconThemeData(color: dark ? Colors.white : gymNight),
      titleTextStyle: TextStyle(
        color: dark ? Colors.white : gymNight,
        fontSize: 20,
        fontWeight: FontWeight.w800,
        letterSpacing: -.3,
      ),
      systemOverlayStyle: gymPulseOverlayStyle(brightness),
      surfaceTintColor: Colors.transparent,
      elevation: 0,
      scrolledUnderElevation: 0,
      centerTitle: true,
    ),
    dialogTheme: DialogThemeData(
      backgroundColor: dark ? const Color(0xFF151E2D) : Colors.white,
      surfaceTintColor: Colors.transparent,
      elevation: 8,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(24),
        side: BorderSide(
          color: dark ? const Color(0xFF293950) : const Color(0xFFDCE6F5),
        ),
      ),
      titleTextStyle: TextStyle(
        color: dark ? Colors.white : gymNight,
        fontSize: 19,
        fontWeight: FontWeight.w800,
      ),
    ),
    datePickerTheme: DatePickerThemeData(
      backgroundColor: dark ? const Color(0xFF151E2D) : Colors.white,
      surfaceTintColor: Colors.transparent,
      headerBackgroundColor: gymAccent,
      headerForegroundColor: Colors.white,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(24)),
    ),
    dropdownMenuTheme: DropdownMenuThemeData(
      menuStyle: MenuStyle(
        backgroundColor: WidgetStatePropertyAll(
          dark ? const Color(0xFF151E2D) : Colors.white,
        ),
        surfaceTintColor: const WidgetStatePropertyAll(Colors.transparent),
        shape: WidgetStatePropertyAll(
          RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
        ),
      ),
    ),
    cardTheme: CardThemeData(
      color: dark ? const Color(0xFF131823) : Colors.white,
      surfaceTintColor: Colors.transparent,
      elevation: 0,
      margin: const EdgeInsets.only(bottom: 12),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(18),
        side: BorderSide(
          color: dark ? const Color(0xFF1E293B) : const Color(0xFFE2E8F0),
          width: 1,
        ),
      ),
    ),
    inputDecorationTheme: InputDecorationTheme(
      filled: true,
      fillColor: dark ? const Color(0xFF151E2D) : Colors.white,
      labelStyle: TextStyle(
        color: dark ? const Color(0xFFCBD5E1) : const Color(0xFF0B0F17),
        fontWeight: FontWeight.w500,
      ),
      border: OutlineInputBorder(
        borderRadius: BorderRadius.circular(14),
        borderSide: BorderSide(
          color: dark
              ? Colors.white.withValues(alpha: .55)
              : const Color(0xFFCBD5E1),
          width: 1.2,
        ),
      ),
      enabledBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(14),
        borderSide: BorderSide(
          color: dark
              ? Colors.white.withValues(alpha: .55)
              : const Color(0xFFCBD5E1),
          width: 1.2,
        ),
      ),
      focusedBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(14),
        borderSide: BorderSide(color: scheme.primary, width: 1.8),
      ),
      errorBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(14),
        borderSide: const BorderSide(color: Color(0xFFEF4444), width: 1.3),
      ),
      focusedErrorBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(14),
        borderSide: const BorderSide(color: Color(0xFFEF4444), width: 1.8),
      ),
      contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 16),
    ),
    filledButtonTheme: FilledButtonThemeData(
      style: ButtonStyle(
        backgroundColor: WidgetStateProperty.resolveWith((states) {
          if (states.contains(WidgetState.disabled)) {
            return dark ? const Color(0xFF403A46) : const Color(0xFFE9E5ED);
          }
          return violet;
        }),
        foregroundColor: WidgetStateProperty.resolveWith(
          (states) => states.contains(WidgetState.disabled)
              ? (dark ? const Color(0xFFADA7B4) : const Color(0xFF817B87))
              : Colors.white,
        ),
        minimumSize: const WidgetStatePropertyAll(Size(48, 52)),
        textStyle: const WidgetStatePropertyAll(
          TextStyle(fontWeight: FontWeight.w700),
        ),
        shape: const WidgetStatePropertyAll(
          RoundedRectangleBorder(
            borderRadius: BorderRadius.all(Radius.circular(14)),
          ),
        ),
        overlayColor: WidgetStatePropertyAll(
          Colors.white.withValues(alpha: .12),
        ),
      ),
    ),
    outlinedButtonTheme: OutlinedButtonThemeData(
      style: OutlinedButton.styleFrom(
        minimumSize: const Size(48, 52),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
        side: BorderSide(color: scheme.outline),
      ),
    ),
    navigationBarTheme: NavigationBarThemeData(
      backgroundColor: dark ? const Color(0xFF1B191F) : Colors.white,
      indicatorColor: dark
          ? Colors.white.withValues(alpha: .18)
          : violet.withValues(alpha: .12),
      iconTheme: WidgetStateProperty.resolveWith(
        (states) => IconThemeData(
          color: states.contains(WidgetState.selected)
              ? (dark ? Colors.white : violet)
              : (dark ? const Color(0xFFC2BDC8) : const Color(0xFF77727D)),
        ),
      ),
      labelTextStyle: WidgetStateProperty.resolveWith(
        (states) => TextStyle(
          fontWeight: states.contains(WidgetState.selected)
              ? FontWeight.w700
              : FontWeight.w500,
          color: states.contains(WidgetState.selected)
              ? (dark ? Colors.white : violet)
              : (dark ? const Color(0xFFC2BDC8) : const Color(0xFF77727D)),
        ),
      ),
    ),
    snackBarTheme: SnackBarThemeData(
      behavior: SnackBarBehavior.floating,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
    ),
    textTheme: baseText.apply(
      bodyColor: scheme.onSurface,
      displayColor: scheme.onSurface,
    ),
  );
}

ThemeData buildMemberTheme(Brightness brightness) => buildTheme(brightness);

/// Shared solid card surface used across dashboard, lists, forms, and settings.
class GymCard extends StatelessWidget {
  const GymCard({
    super.key,
    this.child,
    this.margin,
    this.clipBehavior = Clip.antiAlias,
    this.shape,
    this.tint,
  });

  final Widget? child;
  final EdgeInsetsGeometry? margin;
  final Clip clipBehavior;
  final ShapeBorder? shape;
  final Color? tint;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final dark = theme.brightness == Brightness.dark;
    final cardShape =
        shape ??
        theme.cardTheme.shape ??
        RoundedRectangleBorder(borderRadius: BorderRadius.circular(18));
    final baseColor = dark
        ? (theme.cardTheme.color ?? const Color(0xFF131823))
        : Colors.white;
    final solidColor = tint == null
        ? baseColor
        : Color.lerp(baseColor, tint, dark ? .05 : .04)!;

    return Card(
      margin: margin,
      color: solidColor,
      surfaceTintColor: Colors.transparent,
      shape: cardShape,
      clipBehavior: clipBehavior,
      child: child,
    );
  }
}
