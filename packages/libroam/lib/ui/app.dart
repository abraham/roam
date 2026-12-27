import 'dart:async';

import 'package:libroam/ui/failures.dart';
import 'package:libroam/ui/library_page.dart';
import 'package:libroam/ui/lost_position.dart';
import 'package:libroam/ui/stores/app_store.dart';
import 'package:libroam/ui/theme.dart';
import 'package:material_ui/material_ui.dart';

class LibroamApp extends StatefulWidget {
  const LibroamApp(this.store, {this.observers = const [], super.key});

  final AppStore store;
  final List<NavigatorObserver> observers;

  @override
  State<LibroamApp> createState() => _LibroamAppState();
}

class _LibroamAppState extends State<LibroamApp> {
  late final AppLifecycleListener _listener;
  final _navigator = GlobalKey<NavigatorState>();

  @override
  void initState() {
    super.initState();
    _listener = AppLifecycleListener(onResume: widget.store.resume);
    widget.store.lostPosition.addListener(_askForPosition);
    // It can have happened before the app was opened.
    WidgetsBinding.instance.addPostFrameCallback((_) => _askForPosition());
  }

  @override
  void dispose() {
    _listener.dispose();
    widget.store.lostPosition.removeListener(_askForPosition);
    super.dispose();
  }

  void _askForPosition() {
    final lost = widget.store.lostPosition.value;
    final context = _navigator.currentContext;
    if (lost == null || context == null) return;
    unawaited(askForPosition(context, widget.store, lost));
  }

  @override
  Widget build(BuildContext context) => MaterialApp(
    navigatorKey: _navigator,
    title: 'LibroAM',
    theme: libroamTheme,
    navigatorObservers: widget.observers,
    builder: (context, child) => Failures(widget.store, child: child!),
    home: LibraryPage(widget.store),
  );
}
