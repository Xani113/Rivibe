import 'package:material_ui/material_ui.dart';
import '../core/haptics.dart';

/// Describes a pill-shaped action revealed behind a sliding track row.
class TrackSwipeAction {
  const TrackSwipeAction({
    required this.label,
    required this.icon,
    required this.color,
    required this.onTrigger,
    this.foregroundColor = Colors.white,
  });

  final String label;
  final IconData icon;
  final Color color;
  final Color foregroundColor;
  final VoidCallback onTrigger;
}

/// Non-destructive horizontal swipe wrapper matching the reference screen recording:
/// - Swipe LEFT (`dx < 0`) reveals [rightAction] (e.g. green "Play next" / "Add to queue").
/// - Swipe RIGHT (`dx > 0`) reveals [leftAction] (e.g. purple "Add to library" or red "Remove").
///
/// The row always springs back cleanly after releasing instead of dismissing the item out
/// of the list, and fires a haptic tick the moment the finger crosses the trigger threshold.
class SwipeTrackAction extends StatefulWidget {
  const SwipeTrackAction({
    super.key,
    required this.child,
    this.leftAction,
    this.rightAction,
    this.borderRadius = 14,
    this.threshold = 64,
    this.maxExtent = 128,
  });

  final Widget child;
  final TrackSwipeAction? leftAction;
  final TrackSwipeAction? rightAction;
  final double borderRadius;
  final double threshold;
  final double maxExtent;

  @override
  State<SwipeTrackAction> createState() => _SwipeTrackActionState();
}

class _SwipeTrackActionState extends State<SwipeTrackAction>
    with SingleTickerProviderStateMixin {
  late final AnimationController _resetController = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 420),
  )..addListener(() {
      if (!_dragging) {
        setState(() {
          _dragOffset = _resetAnimation.value;
        });
      }
    });

  Animation<double> _resetAnimation = const AlwaysStoppedAnimation<double>(0.0);
  double _dragOffset = 0.0;
  bool _dragging = false;
  bool _armedLeft = false;
  bool _armedRight = false;

  @override
  void dispose() {
    _resetController.dispose();
    super.dispose();
  }

  void _onDragStart(DragStartDetails details) {
    _resetController.stop();
    _dragging = true;
    _armedLeft = false;
    _armedRight = false;
  }

  void _onDragUpdate(DragUpdateDetails details) {
    final delta = (details.primaryDelta ?? 0.0) * 0.85;
    final canRight = widget.leftAction != null;
    final canLeft = widget.rightAction != null;
    var next = _dragOffset + delta;

    if (!canRight && next > 0) next = 0;
    if (!canLeft && next < 0) next = 0;

    // Gentle rubber-band resistance past the comfortable pill width.
    final absNext = next.abs();
    if (absNext > widget.maxExtent) {
      final extra = (absNext - widget.maxExtent) * 0.25;
      next = (widget.maxExtent + extra) * next.sign;
    }

    final armRight = canRight && next >= widget.threshold;
    final armLeft = canLeft && next <= -widget.threshold;
    if ((armRight && !_armedRight) || (armLeft && !_armedLeft)) {
      RiVibeHaptics.selection();
    }
    _armedRight = armRight;
    _armedLeft = armLeft;

    if (next != _dragOffset) {
      setState(() => _dragOffset = next);
    }
  }

  void _onDragEnd(DragEndDetails details) {
    _dragging = false;
    final triggeredLeft = widget.leftAction != null && _dragOffset >= widget.threshold;
    final triggeredRight = widget.rightAction != null && _dragOffset <= -widget.threshold;

    if (triggeredLeft) {
      RiVibeHaptics.light();
      widget.leftAction!.onTrigger();
    } else if (triggeredRight) {
      RiVibeHaptics.light();
      widget.rightAction!.onTrigger();
    }
    _springBack();
  }

  void _onDragCancel() {
    _dragging = false;
    _springBack();
  }

  void _springBack() {
    _armedLeft = false;
    _armedRight = false;
    final disableAnimations = MediaQuery.disableAnimationsOf(context);
    if (disableAnimations || _dragOffset.abs() < 0.5) {
      setState(() => _dragOffset = 0.0);
      return;
    }
    _resetAnimation = Tween<double>(begin: _dragOffset, end: 0.0).animate(
      CurvedAnimation(parent: _resetController, curve: Curves.easeOutQuart),
    );
    _resetController.forward(from: 0.0);
  }

  @override
  Widget build(BuildContext context) {
    final hasAny = widget.leftAction != null || widget.rightAction != null;
    if (!hasAny) return widget.child;

    final showLeft = widget.leftAction != null && _dragOffset > 2;
    final showRight = widget.rightAction != null && _dragOffset < -2;
    final activeFraction = (_dragOffset.abs() / widget.threshold).clamp(0.0, 1.0);

    return GestureDetector(
      behavior: HitTestBehavior.translucent,
      onHorizontalDragStart: _onDragStart,
      onHorizontalDragUpdate: _onDragUpdate,
      onHorizontalDragEnd: _onDragEnd,
      onHorizontalDragCancel: _onDragCancel,
      child: ClipRRect(
        borderRadius: BorderRadius.circular(widget.borderRadius),
        child: Stack(
          alignment: Alignment.center,
          children: [
            if (showLeft || showRight)
              Positioned.fill(
                child: Row(
                  mainAxisAlignment:
                      showLeft ? MainAxisAlignment.start : MainAxisAlignment.end,
                  children: [
                    Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 6),
                      child: _ActionPill(
                        action: showLeft ? widget.leftAction! : widget.rightAction!,
                        progress: activeFraction,
                        armed: showLeft ? _armedRight : _armedLeft,
                      ),
                    ),
                  ],
                ),
              ),
            Transform.translate(
              offset: Offset(_dragOffset, 0),
              child: widget.child,
            ),
          ],
        ),
      ),
    );
  }
}

class _ActionPill extends StatelessWidget {
  const _ActionPill({
    required this.action,
    required this.progress,
    required this.armed,
  });

  final TrackSwipeAction action;
  final double progress;
  final bool armed;

  @override
  Widget build(BuildContext context) {
    final scale = 0.88 + (armed ? 0.14 : 0.08 * progress);
    return AnimatedScale(
      scale: scale,
      duration: const Duration(milliseconds: 220),
      curve: Curves.easeOutCubic,
      child: AnimatedOpacity(
        opacity: (0.20 + 0.80 * progress).clamp(0.0, 1.0),
        duration: const Duration(milliseconds: 190),
        curve: Curves.easeOut,
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
          decoration: BoxDecoration(
            color: action.color,
            borderRadius: BorderRadius.circular(999),
            boxShadow: armed
                ? [
                    BoxShadow(
                      color: action.color.withValues(alpha: 0.40),
                      blurRadius: 12,
                      offset: const Offset(0, 3),
                    ),
                  ]
                : null,
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(action.icon, size: 17, color: action.foregroundColor),
              if (progress >= 0.45) ...[
                const SizedBox(width: 6),
                Text(
                  action.label,
                  maxLines: 1,
                  style: TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w700,
                    color: action.foregroundColor,
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}
