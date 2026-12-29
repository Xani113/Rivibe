import 'dart:ui' show ImageFilter;

import 'package:material_ui/material_ui.dart';

/// Blurred, translucent surface used by the floating dock.
class Frosted extends StatelessWidget {
  const Frosted({
    super.key,
    required this.radius,
    required this.child,
    this.color = const Color(0xC214151C),
  });

  final double radius;
  final Color color;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final borderRadius = BorderRadius.circular(radius);
    return ClipRRect(
      borderRadius: borderRadius,
      child: BackdropFilter(
        filter: ImageFilter.blur(sigmaX: 16, sigmaY: 16),
        child: DecoratedBox(
          decoration: BoxDecoration(
            color: color,
            borderRadius: borderRadius,
            border: Border.all(color: Colors.white.withValues(alpha: 0.09)),
          ),
          child: Material(type: MaterialType.transparency, child: child),
        ),
      ),
    );
  }
}
