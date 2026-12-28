import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:roam/ui/confirm.dart';
import 'package:roam/ui/failures.dart';
import 'package:roam/ui/library_page.dart';
import 'package:roam/ui/lost_position.dart';
import 'package:roam/ui/page_route.dart';
import 'package:roam/ui/stores/app_store.dart';
import 'package:roam/ui/theme.dart';

class RoamApp extends StatefulWidget {
  const RoamApp(this.store, {this.observers = const [], super.key});

  final AppStore store;
  final List<NavigatorObserver> observers;

  @override
  State<RoamApp> createState() => _RoamAppState();
}

class _RoamAppState extends State<RoamApp> {
  late final AppLifecycleListener _listener;
  final _navigator = GlobalKey<NavigatorState>();

  @override
  void initState() {
    super.initState();
    _listener = AppLifecycleListener(onResume: widget.store.resume);
    widget.store.lostPosition.addListener(_askForPosition);
    widget.store.explainsNotifications.addListener(_explainNotifications);
    // It can have happened before the app was opened.
    WidgetsBinding.instance.addPostFrameCallback((_) => _askForPosition());
  }

  @override
  void dispose() {
    _listener.dispose();
    widget.store.lostPosition.removeListener(_askForPosition);
    widget.store.explainsNotifications.removeListener(_explainNotifications);
    super.dispose();
  }

  void _askForPosition() {
    final lost = widget.store.lostPosition.value;
    final context = _navigator.currentContext;
    if (lost == null || context == null) return;
    unawaited(askForPosition(context, widget.store, lost));
  }

  Future<void> _explainNotifications() async {
    final context = _navigator.currentContext;
    if (!widget.store.explainsNotifications.value || context == null) return;
    final areWanted = await confirm(
      context,
      title: 'Show download progress?',
      text:
          'Roam can show it in a notification while you do something else. '
          'Downloads also work without that.',
      action: 'Allow',
      refusal: 'Not now',
    );
    widget.store.answerNotifications(areWanted: areWanted);
  }

  @override
  Widget build(BuildContext context) => MaterialApp(
    navigatorKey: _navigator,
    title: 'Roam',
    theme: roamTheme,
    navigatorObservers: widget.observers,
    builder: (context, child) => Failures(widget.store, child: child!),
    onGenerateRoute: (settings) => AppPageRoute<void>(
      settings: settings,
      builder: (context) => LibraryPage(widget.store),
    ),
  );
}
