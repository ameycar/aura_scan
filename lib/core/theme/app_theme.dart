import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'app_colors.dart';

enum AuraThemeMode {
  modernLight,
  modernDark,
  executiveGold,
}

final sharedPreferencesProvider = Provider<SharedPreferences>((ref) {
  throw UnimplementedError('SharedPreferences debe inicializarse en main.dart');
});

class ThemeController extends Notifier<AuraThemeMode> {
  static const String _storageKey = 'aura_scan_theme_mode';

  @override
  AuraThemeMode build() {
    final prefs = ref.watch(sharedPreferencesProvider);
    final saved = prefs.getString(_storageKey);
    return AuraThemeMode.values.firstWhere(
      (mode) => mode.name == saved,
      orElse: () => AuraThemeMode.modernLight,
    );
  }

  Future<void> setTheme(AuraThemeMode mode) async {
    state = mode;
    final prefs = ref.read(sharedPreferencesProvider);
    await prefs.setString(_storageKey, mode.name);
  }
}

final themeControllerProvider =
    NotifierProvider<ThemeController, AuraThemeMode>(ThemeController.new);

@immutable
class AuraColorsExtension extends ThemeExtension<AuraColorsExtension> {
  const AuraColorsExtension({
    required this.background,
    required this.surface,
    required this.border,
    required this.textPrimary,
    required this.textSecondary,
    required this.accent,
    required this.accentPressed,
    required this.accentSecondary,
    required this.onAccent,
    required this.success,
    required this.warning,
    required this.danger,
    required this.isExecutiveGold,
  });

  final Color background;
  final Color surface;
  final Color border;
  final Color textPrimary;
  final Color textSecondary;
  final Color accent;
  final Color accentPressed;
  final Color accentSecondary;
  final Color onAccent;
  final Color success;
  final Color warning;
  final Color danger;
  final bool isExecutiveGold;

  static const AuraColorsExtension light = AuraColorsExtension(
    background: AppColors.lightBackground,
    surface: AppColors.lightSurface,
    border: AppColors.lightBorder,
    textPrimary: AppColors.navy,
    textSecondary: AppColors.slate,
    accent: AppColors.primaryBlue,
    accentPressed: AppColors.primaryDark,
    accentSecondary: AppColors.cyan,
    onAccent: Colors.white,
    success: AppColors.success,
    warning: AppColors.warning,
    danger: AppColors.danger,
    isExecutiveGold: false,
  );

  static const AuraColorsExtension dark = AuraColorsExtension(
    background: AppColors.darkBackground,
    surface: AppColors.darkSurface,
    border: AppColors.darkBorder,
    textPrimary: AppColors.darkTextPrimary,
    textSecondary: AppColors.darkTextSecondary,
    accent: AppColors.primaryBlue,
    accentPressed: AppColors.primaryDark,
    accentSecondary: AppColors.cyan,
    onAccent: Colors.white,
    success: AppColors.success,
    warning: AppColors.warning,
    danger: AppColors.danger,
    isExecutiveGold: false,
  );

  static const AuraColorsExtension executiveGold = AuraColorsExtension(
    background: AppColors.goldBackground,
    surface: AppColors.goldSurface,
    border: AppColors.goldBorder,
    textPrimary: AppColors.goldTextPrimary,
    textSecondary: AppColors.goldTextSecondary,
    accent: AppColors.goldAccent,
    accentPressed: AppColors.goldAccentPressed,
    accentSecondary: AppColors.goldAccent,
    onAccent: Color(0xFF080C14),
    success: AppColors.success,
    warning: AppColors.warning,
    danger: AppColors.danger,
    isExecutiveGold: true,
  );

  @override
  AuraColorsExtension copyWith({
    Color? background,
    Color? surface,
    Color? border,
    Color? textPrimary,
    Color? textSecondary,
    Color? accent,
    Color? accentPressed,
    Color? accentSecondary,
    Color? onAccent,
    Color? success,
    Color? warning,
    Color? danger,
    bool? isExecutiveGold,
  }) {
    return AuraColorsExtension(
      background: background ?? this.background,
      surface: surface ?? this.surface,
      border: border ?? this.border,
      textPrimary: textPrimary ?? this.textPrimary,
      textSecondary: textSecondary ?? this.textSecondary,
      accent: accent ?? this.accent,
      accentPressed: accentPressed ?? this.accentPressed,
      accentSecondary: accentSecondary ?? this.accentSecondary,
      onAccent: onAccent ?? this.onAccent,
      success: success ?? this.success,
      warning: warning ?? this.warning,
      danger: danger ?? this.danger,
      isExecutiveGold: isExecutiveGold ?? this.isExecutiveGold,
    );
  }

  @override
  AuraColorsExtension lerp(
    ThemeExtension<AuraColorsExtension>? other,
    double t,
  ) {
    if (other is! AuraColorsExtension) return this;
    return AuraColorsExtension(
      background: Color.lerp(background, other.background, t)!,
      surface: Color.lerp(surface, other.surface, t)!,
      border: Color.lerp(border, other.border, t)!,
      textPrimary: Color.lerp(textPrimary, other.textPrimary, t)!,
      textSecondary: Color.lerp(textSecondary, other.textSecondary, t)!,
      accent: Color.lerp(accent, other.accent, t)!,
      accentPressed: Color.lerp(accentPressed, other.accentPressed, t)!,
      accentSecondary: Color.lerp(accentSecondary, other.accentSecondary, t)!,
      onAccent: Color.lerp(onAccent, other.onAccent, t)!,
      success: Color.lerp(success, other.success, t)!,
      warning: Color.lerp(warning, other.warning, t)!,
      danger: Color.lerp(danger, other.danger, t)!,
      isExecutiveGold: t < 0.5 ? isExecutiveGold : other.isExecutiveGold,
    );
  }
}

extension AuraThemeContext on BuildContext {
  AuraColorsExtension get auraColors =>
      Theme.of(this).extension<AuraColorsExtension>()!;
}

abstract final class AppTheme {
  static ThemeData getTheme(AuraThemeMode mode) {
    final isLight = mode == AuraThemeMode.modernLight;
    final palette = switch (mode) {
      AuraThemeMode.modernLight => AuraColorsExtension.light,
      AuraThemeMode.modernDark => AuraColorsExtension.dark,
      AuraThemeMode.executiveGold => AuraColorsExtension.executiveGold,
    };

    final baseBrightness = isLight ? Brightness.light : Brightness.dark;
    final baseTextTheme = GoogleFonts.interTextTheme(
      isLight ? ThemeData.light().textTheme : ThemeData.dark().textTheme,
    ).apply(
      bodyColor: palette.textPrimary,
      displayColor: palette.textPrimary,
    );

    return ThemeData(
      useMaterial3: true,
      brightness: baseBrightness,
      scaffoldBackgroundColor: palette.background,
      colorScheme: ColorScheme(
        brightness: baseBrightness,
        primary: palette.accent,
        onPrimary: palette.onAccent,
        secondary: palette.accentSecondary,
        onSecondary: palette.onAccent,
        error: palette.danger,
        onError: Colors.white,
        surface: palette.surface,
        onSurface: palette.textPrimary,
        outline: palette.border,
      ),
      textTheme: baseTextTheme.copyWith(
        headlineMedium: baseTextTheme.headlineMedium?.copyWith(
          fontSize: 28,
          fontWeight: FontWeight.w600,
          letterSpacing: -0.5,
        ),
        titleLarge: baseTextTheme.titleLarge?.copyWith(
          fontSize: 22,
          fontWeight: FontWeight.w600,
          letterSpacing: -0.3,
        ),
        titleMedium: baseTextTheme.titleMedium?.copyWith(
          fontSize: 16,
          fontWeight: FontWeight.w600,
        ),
        bodyMedium: baseTextTheme.bodyMedium?.copyWith(
          fontSize: 15,
          fontWeight: FontWeight.w400,
        ),
        labelMedium: baseTextTheme.labelMedium?.copyWith(
          fontSize: 12,
          fontWeight: FontWeight.w500,
          color: palette.textSecondary,
        ),
      ),
      appBarTheme: AppBarTheme(
        backgroundColor: palette.background,
        foregroundColor: palette.textPrimary,
        elevation: 0,
        scrolledUnderElevation: 0,
        centerTitle: false,
        titleTextStyle: baseTextTheme.titleLarge?.copyWith(
          color: palette.textPrimary,
          fontSize: 22,
          fontWeight: FontWeight.w600,
        ),
      ),
      elevatedButtonTheme: ElevatedButtonThemeData(
        style: ElevatedButton.styleFrom(
          backgroundColor: palette.accent,
          foregroundColor: palette.onAccent,
          elevation: 0,
          minimumSize: const Size.fromHeight(50),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(10),
          ),
          textStyle: GoogleFonts.inter(
            fontSize: 15,
            fontWeight: FontWeight.w600,
          ),
        ),
      ),
      outlinedButtonTheme: OutlinedButtonThemeData(
        style: OutlinedButton.styleFrom(
          foregroundColor: palette.textPrimary,
          minimumSize: const Size.fromHeight(48),
          side: BorderSide(color: palette.border),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(10),
          ),
          textStyle: GoogleFonts.inter(
            fontSize: 15,
            fontWeight: FontWeight.w500,
          ),
        ),
      ),
      inputDecorationTheme: InputDecorationTheme(
        filled: true,
        fillColor: palette.surface,
        contentPadding: const EdgeInsets.symmetric(
          horizontal: 16,
          vertical: 14,
        ),
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(10),
          borderSide: BorderSide(color: palette.border),
        ),
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(10),
          borderSide: BorderSide(color: palette.border),
        ),
        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(10),
          borderSide: BorderSide(color: palette.accent, width: 1.5),
        ),
        hintStyle: TextStyle(color: palette.textSecondary),
      ),
      dividerTheme: DividerThemeData(
        color: palette.border,
        thickness: 1,
        space: 1,
      ),
      extensions: [palette],
    );
  }
}
