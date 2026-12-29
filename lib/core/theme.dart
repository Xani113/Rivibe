import 'package:material_ui/material_ui.dart';

class RiVibeColors {
  const RiVibeColors._();

  static const Color bgCanvas = Color(0xFF060608);
  static const Color bgSurface = Color(0xFF0E0F14);
  static const Color bgElevated = Color(0xFF181A22);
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

ThemeData buildRiVibeTheme({
  bool pureBlack = false,
}) {
  final baseText = ThemeData.dark(useMaterial3: true).textTheme;
  final canvas = pureBlack ? RiVibeColors.bgOledCanvas : RiVibeColors.bgCanvas;
  final surface = pureBlack ? RiVibeColors.bgOledSurface : RiVibeColors.bgSurface;
  final primary = pureBlack ? Colors.white : RiVibeColors.accent;
  final secondary = pureBlack ? const Color(0xFFD4D4D8) : RiVibeColors.accentBright;
  final onPrimary = pureBlack ? const Color(0xFF090B10) : Colors.white;

  return ThemeData(
    useMaterial3: true,
    brightness: Brightness.dark,
    scaffoldBackgroundColor: canvas,
    canvasColor: canvas,
    colorScheme: ColorScheme.dark(
      surface: surface,
      primary: primary,
      secondary: secondary,
      error: RiVibeColors.coral,
      onSurface: RiVibeColors.textPrimary,
      onPrimary: onPrimary,
    ),
    textTheme: baseText.apply(
      bodyColor: RiVibeColors.textPrimary,
      displayColor: RiVibeColors.textPrimary,
    ),
    splashFactory: InkSparkle.splashFactory,
    dividerColor: RiVibeColors.borderSubtle,
  );
}
