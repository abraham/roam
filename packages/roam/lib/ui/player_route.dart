import 'dart:async';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:roam/ui/page_route.dart';
import 'package:roam/ui/player_bar.dart';
import 'package:roam/ui/player_page.dart';
import 'package:roam/ui/stores/app_store.dart';

void openPlayer(BuildContext context, AppStore store) =>
    unawaited(Navigator.of(context).push(PlayerRoute(store)));

/// The player bar grows until it is the player, and shrinks back into the bar.
///
/// The page below doesn't move. The cover is a hero, which is above this. For both to
/// move together, neither has a curve, and the animation itself does.
class PlayerRoute extends AppPageRoute<void> {
  PlayerRoute(this.store) : super(builder: (context) => PlayerPage(store));

  static const _curve = Curves.easeOutCubic;

  final AppStore store;

  @override
  bool canTransitionFrom(TransitionRoute<dynamic> previousRoute) => false;

  @override
  TickerFuture didPush() {
    super.didPush();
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
      controller!.animateBack(
        0,
        duration: reverseTransitionDuration,
        curve: _curve,
      );
    }
    return isPopped;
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
  ) => _BackGesture(
    this,
    child: AnimatedBuilder(
      animation: animation,
      builder: (context, child) => _build(context, animation.value, child!),
      child: child,
    ),
  );

  Widget _build(BuildContext context, double progress, Widget page) {
    final screen = Offset.zero & MediaQuery.sizeOf(context);
    final place = Rect.lerp(PlayerBar.placeOn(context), screen, progress)!;
    final corners = BorderRadius.lerp(
      PlayerBar.corners,
      BorderRadius.zero,
      progress,
    )!;
    // There is no bar to shrink into once nothing plays.
    final hasBar = store.playback.state.value != null;
    return Opacity(
      opacity: hasBar ? 1 : progress,
      child: Stack(
        children: [
          ClipRRect(
            clipper: _Clipper(corners.toRRect(place)),
            clipBehavior: progress == 1 ? Clip.none : Clip.antiAlias,
            child: Transform.translate(
              offset: place.topCenter - screen.topCenter,
              child: page,
            ),
          ),
          if (hasBar && progress < 1)
            Positioned.fromRect(
              rect: place,
              child: _BarAbove(store, corners: corners, progress: progress),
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

/// The look of the bar, which fades to show the player.
class _BarAbove extends StatelessWidget {
  const _BarAbove(this.store, {required this.corners, required this.progress});

  static const _controls = Interval(0, 0.3);
  static const _color = Interval(0, 0.6);

  final AppStore store;
  final BorderRadius corners;
  final double progress;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final controls = 1 - _controls.transform(progress);
    // Only a picture. The real ones are in the page below.
    return IgnorePointer(
      child: ExcludeFocus(
        child: ExcludeSemantics(
          child: DecoratedBox(
            position: DecorationPosition.foreground,
            decoration: BoxDecoration(
              borderRadius: corners,
              border: Border.all(
                color: colors.outlineVariant.withValues(alpha: 1 - progress),
              ),
            ),
            child: ClipRRect(
              borderRadius: corners,
              child: ColoredBox(
                // Fading this is faster than fading the whole page.
                color: PlayerBar.color(colors)
                    .withValues(alpha: 1 - _color.transform(progress)),
                child: controls == 0
                    ? null
                    : Align(
                        alignment: Alignment.topCenter,
                        child: Opacity(
                          opacity: controls,
                          child: Material(
                            type: MaterialType.transparency,
                            child: PlayerBarControls(store),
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

/// Shrinks the player while the listener swipes back.
class _BackGesture extends StatefulWidget {
  const _BackGesture(this.route, {required this.child});

  final PlayerRoute route;
  final Widget child;

  @override
  State<_BackGesture> createState() => _BackGestureState();
}

class _BackGestureState extends State<_BackGesture>
    with WidgetsBindingObserver {
  /// How far it gets with a swipe over the whole screen. Only shows what will happen,
  /// so the player stays readable until the listener lets go.
  static const _part = 0.4;

  PlayerRoute get _route => widget.route;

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
