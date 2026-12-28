import 'dart:math';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:roam/ui/page_route.dart';

/// A page that grows out of something on the page below, and shrinks back into it.
///
/// The page below doesn't move. A cover that both have is a hero, which is above this. For
/// them to move together, neither has a curve, and the animation itself does.
abstract class GrowingRoute extends AppPageRoute<void> {
  GrowingRoute({required super.builder});

  static const _curve = Curves.easeOutCubic;

  /// If there is nothing to shrink into, the page gets a bit smaller, and fades.
  static const _smallest = 0.9;

  Rect? _start;
  ModalRoute<dynamic>? _below;

  /// Where on the screen it starts, or null if that isn't there anymore. Everything is laid
  /// out when this is called.
  @protected
  Rect? findStart(BuildContext context, BuildContext? below);

  /// Where the first widget that [isIt] finds is on the page below.
  @protected
  static Rect? placeOf(BuildContext? below, bool Function(Widget) isIt) {
    Element? found;
    void look(Element element) {
      if (found != null) return;
      if (isIt(element.widget)) {
        found = element;
      } else {
        element.visitChildren(look);
      }
    }

    below?.visitChildElements(look);
    final box = found?.findRenderObject() as RenderBox?;
    if (box == null || !box.hasSize) return null;
    return MatrixUtils.transformRect(
      box.getTransformTo(below!.findRenderObject()),
      Offset.zero & box.size,
    );
  }

  @protected
  BorderRadius cornersOf(Rect start);

  /// Covers the page while it is small, and fades.
  @protected
  Color colorOf(BuildContext context);

  /// Fades even sooner.
  @protected
  Widget? pictureOf(BuildContext context) => null;

  @override
  bool canTransitionFrom(TransitionRoute<dynamic> previousRoute) => false;

  @override
  void didChangePrevious(Route<dynamic>? previousRoute) {
    super.didChangePrevious(previousRoute);
    _below = previousRoute is ModalRoute ? previousRoute : null;
  }

  /// Again each time, since the page below can change while it is covered. The first frame
  /// of a change still looks like the last one before it, so this is soon enough.
  void _findStart() => WidgetsBinding.instance.addPostFrameCallback((_) {
    final context = subtreeContext;
    if (context != null) _start = findStart(context, _below?.subtreeContext);
  });

  @override
  TickerFuture didPush() {
    super.didPush();
    _findStart();
    return controller!.animateTo(
      1,
      duration: transitionDuration,
      curve: _curve,
    );
  }

  @override
  bool didPop(void result) {
    final isPopped = super.didPop(result);
    if (controller?.isAnimating ?? false) {
      _findStart();
      controller!.animateBack(
        0,
        duration: reverseTransitionDuration,
        curve: _curve,
      );
    }
    return isPopped;
  }

  @override
  void handleStartBackGesture({double progress = 0}) {
    _findStart();
    super.handleStartBackGesture(progress: progress);
  }

  /// Goes on from where the listener let go. Flutter would start with the whole page.
  @override
  void handleCommitBackGesture() {
    final navigator = this.navigator!;
    if (isCurrent) navigator.pop();
    navigator.didStopUserGesture();
  }

  @override
  Widget buildTransitions(
    BuildContext context,
    Animation<double> animation,
    Animation<double> secondaryAnimation,
    Widget child,
  ) =>
      // Only for when another page opens on top of this, which is the same as for others.
      const FadeForwardsPageTransitionsBuilder().buildTransitions(
        this,
        context,
        kAlwaysCompleteAnimation,
        popGestureInProgress ? kAlwaysDismissedAnimation : secondaryAnimation,
        _BackGesture(
          this,
          child: AnimatedBuilder(
            animation: animation,
            builder: (context, child) =>
                _build(context, animation.value, child!),
            child: child,
          ),
        ),
      );

  Widget _build(BuildContext context, double progress, Widget page) {
    final screen = Offset.zero & MediaQuery.sizeOf(context);
    final start = _start;
    final place = Rect.lerp(
      start ??
          Rect.fromCenter(
            center: screen.center,
            width: screen.width * _smallest,
            height: screen.height * _smallest,
          ),
      screen,
      progress,
    )!;
    final corners = BorderRadius.lerp(
      start == null ? BorderRadius.circular(28) : cornersOf(start),
      BorderRadius.zero,
      progress,
    )!;
    // Fills the place, which can be of another shape than the screen.
    final scale = max(place.width / screen.width, place.height / screen.height);
    return Opacity(
      opacity: start == null ? progress : 1,
      child: Stack(
        children: [
          ClipRRect(
            clipper: _Clipper(corners.toRRect(place)),
            clipBehavior: progress == 1 ? Clip.none : Clip.antiAlias,
            child: Transform(
              transform: Matrix4.diagonal3Values(scale, scale, 1)
                ..setTranslationRaw(
                  place.center.dx - scale * screen.center.dx,
                  place.top,
                  0,
                ),
              child: page,
            ),
          ),
          if (start != null && progress < 1)
            Positioned.fromRect(
              rect: place,
              child: _Above(
                corners: corners,
                progress: progress,
                color: colorOf(context),
                picture: pictureOf(context),
                pictureSize: start.size,
              ),
            ),
        ],
      ),
    );
  }
}

class _Clipper extends CustomClipper<RRect> {
  const _Clipper(this.shape);

  final RRect shape;

  @override
  RRect getClip(Size size) => shape;

  @override
  bool shouldReclip(_Clipper old) => old.shape != shape;
}

/// The look of what the page grows out of, which fades to show the page.
class _Above extends StatelessWidget {
  const _Above({
    required this.corners,
    required this.progress,
    required this.color,
    required this.picture,
    required this.pictureSize,
  });

  static const _pictureFades = Interval(0, 0.3);
  static const _colorFades = Interval(0, 0.6);

  final BorderRadius corners;
  final double progress;
  final Color color;
  final Widget? picture;
  final Size pictureSize;

  @override
  Widget build(BuildContext context) {
    final opacity = 1 - _pictureFades.transform(progress);
    final edge = Theme.of(context).colorScheme.outlineVariant;
    // Only a picture. The real one is in the page below.
    return IgnorePointer(
      child: ExcludeFocus(
        child: ExcludeSemantics(
          child: DecoratedBox(
            position: DecorationPosition.foreground,
            decoration: BoxDecoration(
              borderRadius: corners,
              border: Border.all(color: edge.withValues(alpha: 1 - progress)),
            ),
            child: ClipRRect(
              borderRadius: corners,
              child: ColoredBox(
                // Fading this is faster than fading the whole page.
                color: color.withValues(
                  alpha: 1 - _colorFades.transform(progress),
                ),
                child: opacity == 0 || picture == null
                    ? null
                    : OverflowBox(
                        alignment: Alignment.topCenter,
                        minWidth: pictureSize.width,
                        maxWidth: pictureSize.width,
                        minHeight: pictureSize.height,
                        maxHeight: pictureSize.height,
                        child: Opacity(
                          opacity: opacity,
                          child: Material(
                            type: MaterialType.transparency,
                            child: picture,
                          ),
                        ),
                      ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Shrinks the page while the listener swipes back.
class _BackGesture extends StatefulWidget {
  const _BackGesture(this.route, {required this.child});

  final GrowingRoute route;
  final Widget child;

  @override
  State<_BackGesture> createState() => _BackGestureState();
}

class _BackGestureState extends State<_BackGesture>
    with WidgetsBindingObserver {
  /// How far it gets with a swipe over the whole screen. Only shows what will happen,
  /// so the page stays readable until the listener lets go.
  static const _part = 0.4;

  GrowingRoute get _route => widget.route;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  bool handleStartBackGesture(PredictiveBackEvent backEvent) {
    if (backEvent.isButtonEvent ||
        !_route.isCurrent ||
        !_route.popGestureEnabled) {
      return false;
    }
    _route.handleStartBackGesture(progress: 1 - backEvent.progress * _part);
    return true;
  }

  @override
  void handleUpdateBackGestureProgress(PredictiveBackEvent backEvent) =>
      _route.handleUpdateBackGestureProgress(
        progress: 1 - backEvent.progress * _part,
      );

  @override
  void handleCommitBackGesture() => _route.handleCommitBackGesture();

  @override
  void handleCancelBackGesture() => _route.handleCancelBackGesture();

  @override
  Widget build(BuildContext context) => widget.child;
}
