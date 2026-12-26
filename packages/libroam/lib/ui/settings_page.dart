import 'package:material_ui/material_ui.dart';

class SettingsPage extends StatelessWidget {
  const SettingsPage({super.key});

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('Settings')),
    body: ListView(
      children: [
        const ListTile(
          leading: Icon(Icons.info_outline),
          title: Text('About LibroAM'),
          subtitle: Text(
            'An open-source, independent app for Libro.fm. It is not affiliated '
            'with, endorsed by, or sponsored by Libro.fm.',
          ),
        ),
        ListTile(
          leading: const Icon(Icons.description_outlined),
          title: const Text('Open-source licenses'),
          onTap: () =>
              showLicensePage(context: context, applicationName: 'LibroAM'),
        ),
      ],
    ),
  );
}
