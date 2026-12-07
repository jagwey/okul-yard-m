// ignore: deprecated_member_use
import 'package:flutter/material.dart';

class EditorialColors extends ThemeExtension<EditorialColors> {
  const EditorialColors({
    required this.canvas,
    required this.surface,
    required this.sidebar,
    required this.formulaSurface,
    required this.ink,
    required this.inkMuted,
    required this.hairline,
    required this.accent,
    required this.greenMark,
    required this.redMark,
    required this.amberMark,
    required this.blueMark,
  });

  final Color canvas;
  final Color surface;
  final Color sidebar;
  final Color formulaSurface;
  final Color ink;
  final Color inkMuted;
  final Color hairline;
  final Color accent;
  final Color greenMark;
  final Color redMark;
  final Color amberMark;
  final Color blueMark;

  static const EditorialColors light = EditorialColors(
    canvas: Color(0xFFF7F5F0),
    surface: Color(0xFFFFFEFB),
    sidebar: Color(0xFFEFECE4),
    formulaSurface: Color(0xFFF0EDE5),
    ink: Color(0xFF18181B),
    inkMuted: Color(0xFF57534E),
    hairline: Color(0xFFE5E0D5),
    accent: Color(0xFF1F4E5F),
    greenMark: Color(0xFF2D6A4F),
    redMark: Color(0xFFB23A48),
    amberMark: Color(0xFFB07D1E),
    blueMark: Color(0xFF2B5B84),
  );

  static const EditorialColors dark = EditorialColors(
    canvas: Color(0xFF141413),
    surface: Color(0xFF1C1B19),
    sidebar: Color(0xFF191816),
    formulaSurface: Color(0xFF22211E),
    ink: Color(0xFFF2EFE9),
    inkMuted: Color(0xFFA19C92),
    hairline: Color(0xFF2C2A26),
    accent: Color(0xFF7CB4B8),
    greenMark: Color(0xFF6BBF92),
    redMark: Color(0xFFE07A85),
    amberMark: Color(0xFFE2B14C),
    blueMark: Color(0xFF7FAFD9),
  );

  @override
  EditorialColors copyWith({
    Color? canvas,
    Color? surface,
    Color? sidebar,
    Color? formulaSurface,
    Color? ink,
    Color? inkMuted,
    Color? hairline,
    Color? accent,
    Color? greenMark,
    Color? redMark,
    Color? amberMark,
    Color? blueMark,
  }) {
    return EditorialColors(
      canvas: canvas ?? this.canvas,
      surface: surface ?? this.surface,
      sidebar: sidebar ?? this.sidebar,
      formulaSurface: formulaSurface ?? this.formulaSurface,
      ink: ink ?? this.ink,
      inkMuted: inkMuted ?? this.inkMuted,
      hairline: hairline ?? this.hairline,
      accent: accent ?? this.accent,
      greenMark: greenMark ?? this.greenMark,
      redMark: redMark ?? this.redMark,
      amberMark: amberMark ?? this.amberMark,
      blueMark: blueMark ?? this.blueMark,
    );
  }

  @override
  EditorialColors lerp(ThemeExtension<EditorialColors>? other, double t) {
    if (other is! EditorialColors) return this;
    return EditorialColors(
      canvas: Color.lerp(canvas, other.canvas, t)!,
      surface: Color.lerp(surface, other.surface, t)!,
      sidebar: Color.lerp(sidebar, other.sidebar, t)!,
      formulaSurface: Color.lerp(formulaSurface, other.formulaSurface, t)!,
      ink: Color.lerp(ink, other.ink, t)!,
      inkMuted: Color.lerp(inkMuted, other.inkMuted, t)!,
      hairline: Color.lerp(hairline, other.hairline, t)!,
      accent: Color.lerp(accent, other.accent, t)!,
      greenMark: Color.lerp(greenMark, other.greenMark, t)!,
      redMark: Color.lerp(redMark, other.redMark, t)!,
      amberMark: Color.lerp(amberMark, other.amberMark, t)!,
      blueMark: Color.lerp(blueMark, other.blueMark, t)!,
    );
  }
}

class StudySyncTheme {
  static const Color homeworkGreen = Color(0xFF2D6A4F);
  static const Color confusedRed = Color(0xFFB23A48);
  static const Color examYellow = Color(0xFFB07D1E);
  static const Color formulaBlue = Color(0xFF2B5B84);

  static EditorialColors colorsOf(BuildContext context) {
    return Theme.of(context).extension<EditorialColors>() ??
        (Theme.of(context).brightness == Brightness.dark
            ? EditorialColors.dark
            : EditorialColors.light);
  }

  static ThemeData light() => _build(EditorialColors.light, Brightness.light);
  static ThemeData dark() => _build(EditorialColors.dark, Brightness.dark);

  static ThemeData _build(EditorialColors ed, Brightness brightness) {
    final scheme = ColorScheme.fromSeed(
      seedColor: ed.accent,
      brightness: brightness,
      surface: ed.surface,
    );

    return ThemeData(
      useMaterial3: true,
      brightness: brightness,
      colorScheme: scheme,
      scaffoldBackgroundColor: ed.canvas,
      extensions: <ThemeExtension<dynamic>>[ed],
      dividerTheme: DividerThemeData(
        color: ed.hairline,
        thickness: 1,
        space: 1,
      ),
      appBarTheme: AppBarTheme(
        backgroundColor: ed.canvas,
        foregroundColor: ed.ink,
        elevation: 0,
        scrolledUnderElevation: 0,
        centerTitle: false,
        titleTextStyle: TextStyle(
          color: ed.ink,
          fontSize: 20,
          fontWeight: FontWeight.w600,
          letterSpacing: -0.3,
        ),
      ),
      navigationRailTheme: NavigationRailThemeData(
        backgroundColor: ed.sidebar,
        indicatorColor: ed.accent.withValues(alpha: 0.14),
        selectedIconTheme: IconThemeData(color: ed.accent),
        selectedLabelTextStyle: TextStyle(
          color: ed.ink,
          fontWeight: FontWeight.w600,
          fontSize: 12,
        ),
        unselectedIconTheme: IconThemeData(color: ed.inkMuted),
        unselectedLabelTextStyle: TextStyle(
          color: ed.inkMuted,
          fontSize: 12,
        ),
      ),
      navigationBarTheme: NavigationBarThemeData(
        backgroundColor: ed.sidebar,
        indicatorColor: ed.accent.withValues(alpha: 0.14),
        elevation: 0,
      ),
      cardTheme: CardThemeData(
        color: ed.surface,
        elevation: 0,
        margin: EdgeInsets.zero,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(10),
          side: BorderSide(color: ed.hairline, width: 1),
        ),
      ),
      inputDecorationTheme: InputDecorationTheme(
        filled: true,
        fillColor: ed.surface,
        contentPadding:
            const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(8),
          borderSide: BorderSide(color: ed.hairline),
        ),
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(8),
          borderSide: BorderSide(color: ed.hairline),
        ),
        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(8),
          borderSide: BorderSide(color: ed.accent, width: 1.5),
        ),
      ),
      filledButtonTheme: FilledButtonThemeData(
        style: FilledButton.styleFrom(
          backgroundColor: ed.accent,
          foregroundColor: brightness == Brightness.light
              ? const Color(0xFFFFFEFB)
              : const Color(0xFF141413),
          elevation: 0,
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(8),
          ),
        ),
      ),
      outlinedButtonTheme: OutlinedButtonThemeData(
        style: OutlinedButton.styleFrom(
          foregroundColor: ed.ink,
          side: BorderSide(color: ed.hairline),
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(8),
          ),
        ),
      ),
      textTheme: TextTheme(
        headlineSmall: TextStyle(
          color: ed.ink,
          fontSize: 24,
          fontWeight: FontWeight.w700,
          letterSpacing: -0.4,
          height: 1.25,
        ),
        titleLarge: TextStyle(
          color: ed.ink,
          fontSize: 20,
          fontWeight: FontWeight.w600,
          letterSpacing: -0.3,
        ),
        titleMedium: TextStyle(
          color: ed.ink,
          fontSize: 16,
          fontWeight: FontWeight.w600,
          letterSpacing: -0.1,
        ),
        bodyLarge: TextStyle(
          color: ed.ink,
          fontSize: 15.5,
          height: 1.6,
        ),
        bodyMedium: TextStyle(
          color: ed.ink,
          fontSize: 14.5,
          height: 1.55,
        ),
        bodySmall: TextStyle(
          color: ed.inkMuted,
          fontSize: 12.5,
          height: 1.45,
        ),
        labelSmall: TextStyle(
          color: ed.inkMuted,
          fontSize: 11,
          fontWeight: FontWeight.w600,
          letterSpacing: 1.1,
        ),
      ),
    );
  }
}
