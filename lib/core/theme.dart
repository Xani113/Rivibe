import 'package:material_ui/material_ui.dart';

class RiVibeColors {
  const RiVibeColors._();

  static const Color bgCanvas = Color(0xFF090B10);
  static const Color bgSurface = Color(0xFF0F131B);
  static const Color bgElevated = Color(0xFF161B26);
  static const Color bgOverlay = Color(0xE00B0E15);
  static const Color bgOledCanvas = Color(0xFF000000);
  static const Color bgOledSurface = Color(0xFF0A0A0D);
  static const Color borderSubtle = Color(0x14FFFFFF);
  static const Color borderStrong = Color(0x26FFFFFF);

  static const Color textPrimary = Color(0xFFF4F5F7);
  static const Color textSecondary = Color(0xADF4F5F7);
  static const Color textMuted = Color(0x73F4F5F7);

  static const Color accent = Color(0xFF7C5CFF);
  static const Color accentBright = Color(0xFFA78BFA);
  static const Color accentSoft = Color(0x297C5CFF);
  static const Color coral = Color(0xFFF87171);
  static const Color rose = Color(0xFFEC4899);
}

enum RiVibeAccentPreset {
  violet('Violet', Color(0xFF7C5CFF), Color(0xFFA78BFA)),
  ocean('Ocean', Color(0xFF3B82F6), Color(0xFF60A5FA)),
  emerald('Emerald', Color(0xFF10B981), Color(0xFF34D399)),
  rose('Rose', Color(0xFFEC4899), Color(0xFFF472B6)),
  amber('Amber', Color(0xFFF59E0B), Color(0xFFFBBF24)),
  crimson('Crimson', Color(0xFFEF4444), Color(0xFFF87171));

  const RiVibeAccentPreset(this.label, this.accent, this.accentBright);

  final String label;
  final Color accent;
  final Color accentBright;

  Color get accentSoft => accent.withValues(alpha: 0.16);

  static RiVibeAccentPreset fromName(String? raw) {
    final norm = (raw ?? '').trim().toLowerCase();
    return RiVibeAccentPreset.values.firstWhere(
      (p) => p.name == norm,
      orElse: () => RiVibeAccentPreset.violet,
    );
  }
}

ThemeData buildRiVibeTheme({
  bool pureBlack = false,
  RiVibeAccentPreset accentPreset = RiVibeAccentPreset.violet,
}) {
  final baseText = ThemeData.dark(useMaterial3: true).textTheme;
  final canvas = pureBlack ? RiVibeColors.bgOledCanvas : RiVibeColors.bgCanvas;
  final surface = pureBlack ? RiVibeColors.bgOledSurface : RiVibeColors.bgSurface;

  return ThemeData(
    useMaterial3: true,
    brightness: Brightness.dark,
    scaffoldBackgroundColor: canvas,
    canvasColor: canvas,
    colorScheme: ColorScheme.dark(
      surface: surface,
      primary: accentPreset.accent,
      secondary: accentPreset.accentBright,
      error: RiVibeColors.coral,
      onSurface: RiVibeColors.textPrimary,
      onPrimary: Colors.white,
    ),
    textTheme: baseText.apply(
      bodyColor: RiVibeColors.textPrimary,
      displayColor: RiVibeColors.textPrimary,
    ),
    splashFactory: InkSparkle.splashFactory,
    dividerColor: RiVibeColors.borderSubtle,
  );
}
