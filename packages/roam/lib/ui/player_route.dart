import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:roam/model/remote_data.dart';
import 'package:roam/ui/continue_card.dart';
import 'package:roam/ui/growing_route.dart';
import 'package:roam/ui/player_bar.dart';
import 'package:roam/ui/player_page.dart';
import 'package:roam/ui/stores/app_store.dart';
import 'package:roam/ui/stores/playback_store.dart';
import 'package:roam/ui/theme.dart';

void openPlayer(BuildContext context, AppStore store) =>
    unawaited(Navigator.of(context).push(PlayerRoute(store)));

/// Plays the book of the [ContinueCard], and opens the player before it is there.
void continueBook(BuildContext context, AppStore store, String isbn) {
  if (store.playback.continuing.value != null) return;
  store.play(isbn);
  store.playback.startContinuing(isbn);
  openPlayer(context, store);
}

/// The player bar grows into the player, or the card of the book to continue with.
class PlayerRoute extends GrowingRoute {
  PlayerRoute(this.store) : super(builder: (context) => PlayerPage(store));

  final AppStore store;

  PlaybackStore get _playback => store.playback;

  /// The card is what it came out of until the book is there, and covers the card. From
  /// then on, it belongs to the bar.
  bool get _isCard => _playback.continuing.value != null;

  @override
  void install() {
    super.install();
    if (!_isCard) return;
    controller!.addStatusListener(_leaveCard);
    _playback.state.addListener(_leaveCard);
    _playback.startState.addListener(_closeLater);
  }

  @override
  void dispose() {
    _playback.state.removeListener(_leaveCard);
    _playback.startState.removeListener(_closeLater);
    super.dispose();
  }

  void _leaveCard([_]) {
    final AnimationController(:isCompleted, :isDismissed) = controller!;
    if (isDismissed || isCompleted && _playback.state.value != null) {
      _playback.endContinuing();
    } else if (isCompleted) {
      _closeLater();
    }
  }

  @override
  void didPopNext(Route<dynamic> nextRoute) {
    super.didPopNext(nextRoute);
    if (_isCard) _closeLater();
  }

  /// Goes back to the card if the book can't be started. Not right away: the listener may be
  /// asked where to start, or have just answered that. It also has to be open first, since
  /// Flutter can't turn around while the message about it replaces another one.
  void _closeLater() =>
      unawaited(WidgetsBinding.instance.endOfFrame.then((_) => _close()));

  void _close() {
    if (!isCurrent || !controller!.isCompleted) return;
    if (!_isCard || _playback.state.value != null) return;
    if (_playback.startState.value case Initial() || Failure()) {
      navigator!.pop();
    }
  }

  /// There is no bar once nothing plays.
  @override
  Rect? findStart(BuildContext context, BuildContext? below) => _isCard
      ? GrowingRoute.placeOf(
          below,
          (widget) => widget.key == ContinueCard.shapeKey,
        )
      : _playback.state.value == null
      ? null
      : PlayerBar.placeOn(context);

  @override
  BorderRadius cornersOf(Rect start) =>
      _isCard ? ContinueCard.corners : PlayerBar.corners;

  @override
  Color colorOf(BuildContext context) =>
      switch (store.library.find(_playback.continuing.value ?? '')) {
        final book? => coverColor(book.value.color),
        null => PlayerBar.color(Theme.of(context).colorScheme),
      };

  @override
  Widget pictureOf(BuildContext context) =>
      switch (_playback.continuing.value) {
        final isbn? => ContinueCardPicture(store, isbn),
        null => PlayerBarControls(store),
      };
}
