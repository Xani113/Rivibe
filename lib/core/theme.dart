import 'package:material_ui/material_ui.dart';
import 'package:google_fonts/google_fonts.dart';

class RiVibeColors {
  const RiVibeColors._();

  static const Color bgCanvas = Color(0xFF090B10);
  static const Color bgSurface = Color(0xFF0F131B);
  static const Color bgElevated = Color(0xFF161B26);
  static const Color bgOverlay = Color(0xE00B0E15);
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

ThemeData buildRiVibeTheme() {
  final baseText = ThemeData.dark(useMaterial3: true).textTheme;
  String? jakartaFamily;
  try {
    jakartaFamily = GoogleFonts.plusJakartaSans().fontFamily;
  } catch (_) {
    jakartaFamily = null;
  }
  final jakartaText = jakartaFamily != null
      ? baseText.apply(fontFamily: jakartaFamily)
      : baseText;

  return ThemeData(
    useMaterial3: true,
    brightness: Brightness.dark,
    scaffoldBackgroundColor: RiVibeColors.bgCanvas,
    canvasColor: RiVibeColors.bgCanvas,
    colorScheme: const ColorScheme.dark(
      surface: RiVibeColors.bgSurface,
      primary: RiVibeColors.accent,
      secondary: RiVibeColors.accentBright,
      error: RiVibeColors.coral,
      onSurface: RiVibeColors.textPrimary,
      onPrimary: Colors.white,
    ),
    textTheme: jakartaText.apply(
      bodyColor: RiVibeColors.textPrimary,
      displayColor: RiVibeColors.textPrimary,
    ),
    splashFactory: InkSparkle.splashFactory,
    dividerColor: RiVibeColors.borderSubtle,
  );
}

TextStyle brandCursiveStyle({double fontSize = 22, Color color = RiVibeColors.textPrimary}) {
  try {
    return GoogleFonts.dancingScript(
      fontSize: fontSize,
      fontWeight: FontWeight.w700,
      color: color,
      letterSpacing: 0.3,
    );
  } catch (_) {
    return TextStyle(
      fontSize: fontSize,
      fontWeight: FontWeight.w700,
      fontStyle: FontStyle.italic,
      color: color,
      letterSpacing: 0.3,
    );
  }
}
