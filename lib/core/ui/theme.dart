import 'package:material_ui/material_ui.dart';

/// Koyu, neon vurgulu "futuristik" tema.
class AppColors {
  static const bg = Color(0xFF05080F);
  static const surface = Color(0xFF0C1322);
  static const surfaceHigh = Color(0xFF131C30);
  static const border = Color(0x3329E6FF);
  static const cyan = Color(0xFF29E6FF);
  static const violet = Color(0xFF8A5CFF);
  static const lime = Color(0xFFB6FF3B);
  static const amber = Color(0xFFFFB547);
  static const red = Color(0xFFFF5C7A);
  static const text = Color(0xFFE8F1FF);
  static const textDim = Color(0xFF8A98B5);

  static const accentGradient = LinearGradient(
    colors: [cyan, violet],
    begin: Alignment.topLeft,
    end: Alignment.bottomRight,
  );
}

ThemeData buildTheme() {
  final scheme = const ColorScheme.dark(
    primary: AppColors.cyan,
    onPrimary: Color(0xFF00141A),
    secondary: AppColors.violet,
    tertiary: AppColors.lime,
    surface: AppColors.surface,
    onSurface: AppColors.text,
    surfaceContainerHighest: AppColors.surfaceHigh,
    error: AppColors.red,
    outline: AppColors.border,
  );

  final border = OutlineInputBorder(
    borderRadius: BorderRadius.circular(14),
    borderSide: const BorderSide(color: Color(0x22FFFFFF)),
  );

  return ThemeData(
    useMaterial3: true,
    colorScheme: scheme,
    scaffoldBackgroundColor: AppColors.bg,
    splashFactory: InkSparkle.splashFactory,
    visualDensity: VisualDensity.compact,
    appBarTheme: const AppBarTheme(
      backgroundColor: Colors.transparent,
      surfaceTintColor: Colors.transparent,
      elevation: 0,
      centerTitle: false,
      titleTextStyle: TextStyle(fontSize: 22, fontWeight: FontWeight.w700, letterSpacing: 0.3, color: AppColors.text),
    ),
    cardTheme: CardThemeData(
      color: AppColors.surface,
      elevation: 0,
      margin: EdgeInsets.zero,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(20),
        side: const BorderSide(color: Color(0x1AFFFFFF)),
      ),
    ),
    inputDecorationTheme: InputDecorationTheme(
      filled: true,
      fillColor: const Color(0xFF0A1120),
      isDense: true,
      contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 14),
      border: border,
      enabledBorder: border,
      focusedBorder: border.copyWith(borderSide: const BorderSide(color: AppColors.cyan, width: 1.4)),
      labelStyle: const TextStyle(color: AppColors.textDim),
    ),
    navigationBarTheme: NavigationBarThemeData(
      backgroundColor: const Color(0xEE070C17),
      indicatorColor: AppColors.cyan.withValues(alpha: 0.16),
      height: 68,
      labelTextStyle: WidgetStateProperty.resolveWith(
        (s) => TextStyle(
          fontSize: 12,
          fontWeight: s.contains(WidgetState.selected) ? FontWeight.w700 : FontWeight.w500,
          color: s.contains(WidgetState.selected) ? AppColors.cyan : AppColors.textDim,
        ),
      ),
      iconTheme: WidgetStateProperty.resolveWith(
        (s) => IconThemeData(color: s.contains(WidgetState.selected) ? AppColors.cyan : AppColors.textDim),
      ),
    ),
    floatingActionButtonTheme: const FloatingActionButtonThemeData(
      backgroundColor: AppColors.cyan,
      foregroundColor: Color(0xFF00141A),
    ),
    chipTheme: ChipThemeData(
      backgroundColor: AppColors.surface,
      selectedColor: AppColors.cyan.withValues(alpha: 0.18),
      side: const BorderSide(color: Color(0x22FFFFFF)),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
      labelStyle: const TextStyle(color: AppColors.text),
    ),
    segmentedButtonTheme: SegmentedButtonThemeData(
      style: ButtonStyle(
        side: const WidgetStatePropertyAll(BorderSide(color: Color(0x33FFFFFF))),
        backgroundColor: WidgetStateProperty.resolveWith(
          (s) => s.contains(WidgetState.selected) ? AppColors.cyan.withValues(alpha: 0.18) : Colors.transparent,
        ),
      ),
    ),
    pageTransitionsTheme: const PageTransitionsTheme(
      builders: {TargetPlatform.android: FadeForwardsPageTransitionsBuilder()},
    ),
    dividerTheme: const DividerThemeData(color: Color(0x14FFFFFF)),
  );
}
