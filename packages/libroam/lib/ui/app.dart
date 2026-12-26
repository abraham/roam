import 'package:libroam/ui/library_page.dart';
import 'package:libroam/ui/stores/app_store.dart';
import 'package:libroam/ui/theme.dart';
import 'package:material_ui/material_ui.dart';

class LibroamApp extends StatelessWidget {
  const LibroamApp(this.store, {super.key});

  final AppStore store;

  @override
  Widget build(BuildContext context) => MaterialApp(
    title: 'LibroAM',
    theme: libroamTheme,
    home: LibraryPage(store),
  );
}
