import 'package:material_ui/material_ui.dart';

/// Wraps a bottom sheet or overlay panel so users can swipe down on the drag
/// handle, any non-scrolling header, or while scrolled to the top of its scroll
/// body to dismiss the sheet smoothly.
class SwipeDownDismissSheet extends StatefulWidget {
  const SwipeDownDismissSheet({
    super.key,
    required this.onDismiss,
    required this.child,
    this.dismissThreshold = 68.0,
    this.dismissVelocity = 360.0,
    this.handlePadding = const EdgeInsets.only(top: 10, bottom: 6),
    this.showDragHandle = true,
  });

  final VoidCallback onDismiss;
  final Widget child;
  final double dismissThreshold;
  final double dismissVelocity;
  final EdgeInsetsGeometry handlePadding;
  final bool showDragHandle;

  @override
  State<SwipeDownDismissSheet> createState() => _SwipeDownDismissSheetState();
}

class _SwipeDownDismissSheetState extends State<SwipeDownDismissSheet>
    with SingleTickerProviderStateMixin {
  double _dragOffset = 0.0;
  bool _dismissed = false;
  late final AnimationController _snapController = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 180),
  );
  double _snapFrom = 0.0;

  @override
  void initState() {
    super.initState();
    _snapController.addListener(() {
      if (!mounted || _dismissed) return;
      final t = Curves.easeOutCubic.transform(_snapController.value);
      setState(() => _dragOffset = _snapFrom * (1.0 - t));
    });
  }

  @override
  void dispose() {
    _snapController.dispose();
    super.dispose();
  }

  void _beginDrag() {
    if (_dismissed) return;
    _snapController.stop();
  }

  void _updateDrag(double dy) {
    if (_dismissed) return;
    _snapController.stop();
    final next = (_dragOffset + dy).clamp(0.0, 420.0);
    if ((next - _dragOffset).abs() < 0.25) return;
    setState(() => _dragOffset = next);
  }

  void _endDrag(double velocityY) {
    if (_dismissed) return;
    if (_dragOffset >= widget.dismissThreshold ||
        (velocityY >= widget.dismissVelocity && _dragOffset >= 12.0)) {
      _triggerDismiss();
      return;
    }
    if (_dragOffset > 0.0) {
      _snapFrom = _dragOffset;
      _snapController.forward(from: 0.0);
    }
  }

  void _cancelDrag() {
    if (_dismissed || _dragOffset <= 0.0) return;
    _snapFrom = _dragOffset;
    _snapController.forward(from: 0.0);
  }

  void _triggerDismiss() {
    if (_dismissed) return;
    _dismissed = true;
    widget.onDismiss();
  }

  bool _handleScrollNotification(ScrollNotification notification) {
    if (_dismissed) return false;
    if (notification is ScrollStartNotification) {
      if (notification.depth == 0) {
        _beginDrag();
      }
      return false;
    }
    if (notification is OverscrollNotification) {
      if (notification.overscroll < 0) {
        _updateDrag(-notification.overscroll);
        return true;
      }
      return false;
    }
    if (notification is ScrollUpdateNotification) {
      final dy = notification.dragDetails?.delta.dy ?? 0.0;
      if (_dragOffset > 0.0 && dy < 0.0) {
        _updateDrag(dy);
        return true;
      }
      return false;
    }
    if (notification is ScrollEndNotification) {
      if (_dragOffset > 0.0) {
        final v = notification.dragDetails?.primaryVelocity ?? 0.0;
        _endDrag(v);
      }
      return false;
    }
    return false;
  }

  @override
  Widget build(BuildContext context) {
    final content = Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (widget.showDragHandle)
          GestureDetector(
            key: const ValueKey('sheet-swipe-handle'),
            behavior: HitTestBehavior.opaque,
            onVerticalDragStart: (_) => _beginDrag(),
            onVerticalDragUpdate: (d) => _updateDrag(d.delta.dy),
            onVerticalDragEnd: (d) => _endDrag(d.primaryVelocity ?? 0.0),
            onVerticalDragCancel: _cancelDrag,
            child: Padding(
              padding: widget.handlePadding,
              child: Center(
                child: Container(
                  width: 36,
                  height: 4,
                  decoration: BoxDecoration(
                    color: Colors.white.withValues(alpha: 0.26),
                    borderRadius: BorderRadius.circular(2),
                  ),
                ),
              ),
            ),
          ),
        Flexible(
          fit: FlexFit.loose,
          child: NotificationListener<ScrollNotification>(
            onNotification: _handleScrollNotification,
            child: widget.child,
          ),
        ),
      ],
    );

    return Transform.translate(
      offset: Offset(0, _dragOffset),
      child: GestureDetector(
        behavior: HitTestBehavior.translucent,
        onVerticalDragStart: (_) => _beginDrag(),
        onVerticalDragUpdate: (d) => _updateDrag(d.delta.dy),
        onVerticalDragEnd: (d) => _endDrag(d.primaryVelocity ?? 0.0),
        onVerticalDragCancel: _cancelDrag,
        child: content,
      ),
    );
  }
}
