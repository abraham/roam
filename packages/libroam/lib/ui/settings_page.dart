import 'package:libroam/model/account_state.dart';
import 'package:libroam/model/remote_data.dart';
import 'package:libroam/ui/book_actions.dart';
import 'package:libroam/ui/confirm.dart';
import 'package:libroam/ui/stores/app_store.dart';
import 'package:libroam/ui/time.dart';
import 'package:material_ui/material_ui.dart';

void openSettings(BuildContext context, AppStore store) => Navigator.of(context)
    .push(MaterialPageRoute<void>(builder: (context) => SettingsPage(store)));

class SettingsPage extends StatelessWidget {
  const SettingsPage(this.store, {super.key});

  final AppStore store;

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('Settings')),
    body: ListenableBuilder(
      listenable: Listenable.merge([
        store.account.account,
        store.library.refreshState,
        store.library.updatedAt,
      ]),
      builder: (context, _) => ListView(
        children: [
          if (store.account.account.value case final HasAccount account)
            ..._account(context, account),
          const _Header('About'),
          const ListTile(
            leading: Icon(Icons.info_outline),
            title: Text('LibroAM'),
            subtitle: Text(
              'An open-source, independent app for Libro.fm. It is not '
              'affiliated with, endorsed by, or sponsored by Libro.fm.',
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
    ),
  );

  List<Widget> _account(BuildContext context, HasAccount account) => [
    const _Header('Account'),
    ListTile(
      leading: const Icon(Icons.person_outline),
      title: Text(account.email),
      subtitle: Text(
        account.isSignedIn ? 'Signed in to Libro.fm' : 'Signed out',
      ),
    ),
    if (account.isSignedIn) ...[
      _update(),
      ListTile(
        leading: const Icon(Icons.logout),
        title: const Text('Sign out'),
        subtitle: const Text('Your books and downloads stay on this device.'),
        onTap: store.account.signOut,
      ),
    ] else
      ListTile(
        leading: const Icon(Icons.login),
        title: const Text('Sign back in'),
        onTap: () => openSignIn(Navigator.of(context), store),
      ),
    ListTile(
      leading: const Icon(Icons.delete_outline),
      title: const Text('Remove account'),
      subtitle: const Text('Deletes everything from this device.'),
      onTap: () => _removeAccount(context),
    ),
  ];

  /// The same as pulling down the library, for those who can't.
  Widget _update() {
    final isUpdating = store.library.refreshState.value is Pending;
    final updatedAt = store.library.updatedAt.value;
    return ListTile(
      leading: const Icon(Icons.sync),
      title: const Text('Update library'),
      subtitle: Text(
        isUpdating
            ? 'Updating…'
            : updatedAt == null
            ? 'Not updated yet'
            : 'Last updated '
                  '${formatAgo(DateTime.now().difference(updatedAt))}',
      ),
      enabled: !isUpdating,
      onTap: store.library.refresh,
    );
  }

  Future<void> _removeAccount(BuildContext context) async {
    final navigator = Navigator.of(context);
    final isSure = await confirm(
      context,
      title: 'Remove account?',
      text:
          'This deletes your library, downloads, and listening progress from '
          "this device. LibroAM doesn't save progress to Libro.fm yet, so your "
          'place in books you listened to here will be lost.\n\n'
          'Your books stay in your Libro.fm account.',
      action: 'Remove',
    );
    if (!isSure) return;
    store.removeAccount();
    navigator.popUntil((route) => route.isFirst);
  }
}

class _Header extends StatelessWidget {
  const _Header(this.text);

  final String text;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.fromLTRB(16, 24, 16, 8),
    child: Semantics(
      header: true,
      child: Text(
        text,
        style: Theme.of(context).textTheme.titleSmall
            ?.copyWith(color: Theme.of(context).colorScheme.primary),
      ),
    ),
  );
}
