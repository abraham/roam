import 'dart:async';

import 'package:material_ui/material_ui.dart';

/// Opens a page on top of this one.
void openPage(BuildContext context, WidgetBuilder builder) =>
    unawaited(Navigator.of(context).push(AppPageRoute<void>(builder: builder)));

/// The route of every page.
///
/// While pages change, Flutter moves pictures of them, which is faster. It would take those
/// in the first frame, but heroes, such as the player bar, only leave their pages after
/// that. Then they would be there twice: the real one, and one that moves away with the
/// picture. So this has the pictures taken in the second frame.
class AppPageRoute<T> extends MaterialPageRoute<T> {
  AppPageRoute({required super.builder, super.settings});

  var _hasHeroes = false;

  @override
  bool get allowSnapshotting => !_hasHeroes;

  void _waitForHeroes() {
    _hasHeroes = true;
    WidgetsBinding.instance.addPostFrameCallback((_) => _hasHeroes = false);
  }

  @override
  TickerFuture didPush() {
    _waitForHeroes();
    return super.didPush();
  }

  @override
  bool didPop(T? result) {
    _waitForHeroes();
    return super.didPop(result);
  }

  /// Another page covers this one.
  @override
  void didChangeNext(Route<dynamic>? nextRoute) {
    _waitForHeroes();
    super.didChangeNext(nextRoute);
  }

  /// This one is there again.
  @override
  void didPopNext(Route<dynamic> nextRoute) {
    _waitForHeroes();
    super.didPopNext(nextRoute);
  }
}
