import 'package:material_ui/material_ui.dart';

class EtonifyFadeScalePageTransitionsBuilder extends PageTransitionsBuilder {
  const EtonifyFadeScalePageTransitionsBuilder();

  @override
  Duration get transitionDuration => const Duration(milliseconds: 260);

  @override
  Duration get reverseTransitionDuration => const Duration(milliseconds: 200);

  @override
  Widget buildTransitions<T>(
    PageRoute<T> route,
    BuildContext context,
    Animation<double> animation,
    Animation<double> secondaryAnimation,
    Widget child,
  ) {
    if (MediaQuery.disableAnimationsOf(context)) return child;
    return _FadeScaleTransition(animation: animation, child: child);
  }
}

class _FadeScaleTransition extends StatefulWidget {
  const _FadeScaleTransition({required this.animation, required this.child});

  final Animation<double> animation;
  final Widget child;

  @override
  State<_FadeScaleTransition> createState() => _FadeScaleTransitionState();
}

class _FadeScaleTransitionState extends State<_FadeScaleTransition> {
  late CurvedAnimation _progress = _createProgress();

  CurvedAnimation _createProgress() => CurvedAnimation(
    parent: widget.animation,
    curve: Curves.easeOutCubic,
    reverseCurve: Curves.easeInCubic,
  );

  @override
  void didUpdateWidget(covariant _FadeScaleTransition oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.animation == oldWidget.animation) return;
    _progress.dispose();
    _progress = _createProgress();
  }

  @override
  void dispose() {
    _progress.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return FadeTransition(
      opacity: _progress,
      child: ScaleTransition(
        scale: _progress.drive(Tween<double>(begin: .985, end: 1)),
        child: widget.child,
      ),
    );
  }
}
