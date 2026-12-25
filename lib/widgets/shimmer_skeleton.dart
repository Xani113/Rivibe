import 'package:material_ui/material_ui.dart';

/// Shared shimmer pulse driver honoring `MediaQuery.disableAnimationsOf(context)`.
class _ShimmerScope extends StatefulWidget {
  const _ShimmerScope({required this.child});
  final Widget child;

  @override
  State<_ShimmerScope> createState() => _ShimmerScopeState();
}

class _ShimmerScopeState extends State<_ShimmerScope>
    with SingleTickerProviderStateMixin {
  AnimationController? _controller;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final disableAnimations = MediaQuery.disableAnimationsOf(context);
    if (disableAnimations) {
      _controller?.stop();
      _controller?.dispose();
      _controller = null;
    } else {
      _controller ??= AnimationController(
        vsync: this,
        duration: const Duration(milliseconds: 1250),
      )..repeat();
    }
  }

  @override
  void dispose() {
    _controller?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final controller = _controller;
    if (controller == null) {
      return _ShimmerInherited(progress: null, child: widget.child);
    }
    return AnimatedBuilder(
      animation: controller,
      builder: (_, child) =>
          _ShimmerInherited(progress: controller.value, child: child!),
      child: widget.child,
    );
  }
}

class _ShimmerInherited extends InheritedWidget {
  const _ShimmerInherited({required this.progress, required super.child});

  /// Null when reduced motion is active; otherwise 0.0 -> 1.0.
  final double? progress;

  static double? maybeOf(BuildContext context) {
    return context.dependOnInheritedWidgetOfExactType<_ShimmerInherited>()?.progress;
  }

  @override
  bool updateShouldNotify(_ShimmerInherited oldWidget) =>
      oldWidget.progress != progress;
}

class ShimmerBox extends StatelessWidget {
  const ShimmerBox({
    super.key,
    this.width,
    required this.height,
    this.borderRadius = 8,
  });

  final double? width;
  final double height;
  final double borderRadius;

  @override
  Widget build(BuildContext context) {
    final progress = _ShimmerInherited.maybeOf(context);
    const base = Color(0xFF141923);
    const highlight = Color(0xFF232B3D);

    final decoration = progress == null
        ? BoxDecoration(
            color: base,
            borderRadius: BorderRadius.circular(borderRadius),
          )
        : BoxDecoration(
            borderRadius: BorderRadius.circular(borderRadius),
            gradient: LinearGradient(
              begin: Alignment(-1.4 + progress * 2.8, 0),
              end: Alignment(-0.4 + progress * 2.8, 0),
              colors: const [base, highlight, base],
            ),
          );

    return ExcludeSemantics(
      child: Container(
        width: width,
        height: height,
        decoration: decoration,
      ),
    );
  }
}

class ShimmerTrackList extends StatelessWidget {
  const ShimmerTrackList({
    super.key,
    this.itemCount = 4,
    this.padding = EdgeInsets.zero,
    this.semanticLabel = 'Loading tracks',
  });

  final int itemCount;
  final EdgeInsetsGeometry padding;
  final String semanticLabel;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      label: semanticLabel,
      liveRegion: true,
      child: _ShimmerScope(
        child: Padding(
          padding: padding,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: List.generate(itemCount, (index) {
              return const Padding(
                padding: EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                child: Row(
                  children: [
                    ShimmerBox(width: 44, height: 44, borderRadius: 9),
                    SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          ShimmerBox(width: 168, height: 12, borderRadius: 6),
                          SizedBox(height: 8),
                          ShimmerBox(width: 112, height: 10, borderRadius: 5),
                        ],
                      ),
                    ),
                    SizedBox(width: 12),
                    ShimmerBox(width: 22, height: 22, borderRadius: 11),
                  ],
                ),
              );
            }),
          ),
        ),
      ),
    );
  }
}

class ShimmerShelfStrip extends StatelessWidget {
  const ShimmerShelfStrip({
    super.key,
    this.itemCount = 4,
    this.semanticLabel = 'Loading recommendations',
  });

  final int itemCount;
  final String semanticLabel;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      label: semanticLabel,
      liveRegion: true,
      child: _ShimmerScope(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              const ShimmerBox(width: 140, height: 15, borderRadius: 6),
              const SizedBox(height: 12),
              SizedBox(
                height: 156,
                child: Row(
                  children: List.generate(itemCount, (index) {
                    return Expanded(
                      child: Padding(
                        padding: EdgeInsets.only(right: index == itemCount - 1 ? 0 : 10),
                        child: const Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Expanded(child: ShimmerBox(height: 112, borderRadius: 12)),
                            SizedBox(height: 8),
                            ShimmerBox(width: 78, height: 10, borderRadius: 5),
                            SizedBox(height: 5),
                            ShimmerBox(width: 52, height: 9, borderRadius: 5),
                          ],
                        ),
                      ),
                    );
                  }),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class ShimmerStatsSkeleton extends StatelessWidget {
  const ShimmerStatsSkeleton({
    super.key,
    this.semanticLabel = 'Loading listening stats',
  });

  final String semanticLabel;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      label: semanticLabel,
      liveRegion: true,
      child: _ShimmerScope(
        child: const Padding(
          padding: EdgeInsets.fromLTRB(16, 14, 16, 16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Row(
                children: [
                  Expanded(child: ShimmerBox(height: 78, borderRadius: 14)),
                  SizedBox(width: 10),
                  Expanded(child: ShimmerBox(height: 78, borderRadius: 14)),
                  SizedBox(width: 10),
                  Expanded(child: ShimmerBox(height: 78, borderRadius: 14)),
                ],
              ),
              SizedBox(height: 18),
              ShimmerBox(width: 132, height: 14, borderRadius: 6),
              SizedBox(height: 10),
              ShimmerBox(height: 110, borderRadius: 14),
              SizedBox(height: 18),
              ShimmerBox(width: 110, height: 14, borderRadius: 6),
              SizedBox(height: 10),
              ShimmerBox(height: 48, borderRadius: 10),
              SizedBox(height: 8),
              ShimmerBox(height: 48, borderRadius: 10),
              SizedBox(height: 8),
              ShimmerBox(height: 48, borderRadius: 10),
            ],
          ),
        ),
      ),
    );
  }
}
