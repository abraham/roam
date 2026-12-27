import 'package:libroam/ui/library_page.dart';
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

  @override
  void initState() {
    super.initState();
    _listener = AppLifecycleListener(onResume: widget.store.resume);
  }

  @override
  void dispose() {
    _listener.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => MaterialApp(
    title: 'LibroAM',
    theme: libroamTheme,
    navigatorObservers: widget.observers,
    home: LibraryPage(widget.store),
  );
}
