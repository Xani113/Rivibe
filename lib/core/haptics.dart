import 'package:flutter/services.dart';

/// Lightweight tactile feedback helper gated by user settings.
class RiVibeHaptics {
  const RiVibeHaptics._();

  static bool enabled = true;

  static void selection() {
    if (!enabled) return;
    HapticFeedback.selectionClick();
  }

  static void light() {
    if (!enabled) return;
    HapticFeedback.lightImpact();
  }

  static void medium() {
    if (!enabled) return;
    HapticFeedback.mediumImpact();
  }
}
