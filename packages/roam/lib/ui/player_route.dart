import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:roam/ui/growing_route.dart';
import 'package:roam/ui/player_bar.dart';
import 'package:roam/ui/player_page.dart';
import 'package:roam/ui/stores/app_store.dart';

void openPlayer(BuildContext context, AppStore store) =>
    unawaited(Navigator.of(context).push(PlayerRoute(store)));

/// The player bar grows into the player.
class PlayerRoute extends GrowingRoute {
  PlayerRoute(this.store) : super(builder: (context) => PlayerPage(store));

  final AppStore store;

  /// There is no bar once nothing plays.
  @override
  Rect? findStart(BuildContext context, BuildContext? below) =>
      store.playback.state.value == null ? null : PlayerBar.placeOn(context);

  @override
  BorderRadius cornersOf(Rect start) => PlayerBar.corners;

  @override
  Color colorOf(BuildContext context) =>
      PlayerBar.color(Theme.of(context).colorScheme);

  @override
  Widget pictureOf(BuildContext context) => PlayerBarControls(store);
}
