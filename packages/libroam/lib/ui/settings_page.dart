import 'package:clock/clock.dart';
import 'package:flutter/services.dart' show appBuildName;
import 'package:libroam/model/account_state.dart';
import 'package:libroam/model/messages.dart';
import 'package:libroam/model/remote_data.dart';
import 'package:libroam/model/settings.dart';
import 'package:libroam/ui/book_actions.dart';
import 'package:libroam/ui/confirm.dart';
import 'package:libroam/ui/downloads_page.dart';
import 'package:libroam/ui/speed_sheet.dart';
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
        store.settings,
      ]),
      builder: (context, _) => ListView(
        children: [
          if (store.account.account.value case final HasAccount account)
            ..._account(context, account),
          const _Header('Listening'),
          ..._listening(context, store.settings.value),
          const _Header('About'),
          const ListTile(
            leading: Icon(Icons.info_outline),
            title: Text('LibroAM ${appBuildName ?? '(development)'}'),
            subtitle: Text(
              'An open-source, independent app for Libro.fm. It is not '
              'affiliated with, endorsed by, or sponsored by Libro.fm.',
            ),
          ),
          ListTile(
            leading: const Icon(Icons.description_outlined),
            title: const Text('Open-source licenses'),
            onTap: () => showLicensePage(
              context: context,
              applicationName: 'LibroAM',
              applicationVersion: appBuildName,
            ),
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
    ListTile(
      leading: const Icon(Icons.download_outlined),
      title: const Text('Downloads'),
      subtitle: const Text('See how much space they take.'),
      onTap: () => openDownloads(context, store),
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

  List<Widget> _listening(BuildContext context, Settings settings) => [
    ListTile(
      leading: const Icon(Icons.speed_rounded),
      title: const Text('Speed'),
      subtitle: Text(
        '${formatSpeed(settings.speed)}, for books without a speed of their own',
      ),
      onTap: () => openSpeed(
        context,
        speed: settings.speed,
        text: 'For books without a speed of their own.',
        onChanged: (speed) =>
            store.changeSettings(store.settings.value.copyWith(speed: speed)),
      ),
    ),
    _skip(
      context,
      'Skip back',
      const Icon(Icons.replay_rounded),
      settings.skipBack,
      (skip) =>
          store.changeSettings(store.settings.value.copyWith(skipBack: skip)),
    ),
    _skip(
      context,
      'Skip forward',
      Transform.flip(flipX: true, child: const Icon(Icons.replay_rounded)),
      settings.skipForward,
      (skip) => store.changeSettings(
        store.settings.value.copyWith(skipForward: skip),
      ),
    ),
  ];

  static Widget _skip(
    BuildContext context,
    String title,
    Widget icon,
    Duration current,
    ValueChanged<Duration> onChanged,
  ) => ListTile(
    leading: icon,
    title: Text(title),
    subtitle: Text('${current.inSeconds} seconds'),
    onTap: () async {
      final chosen = await showDialog<Duration>(
        context: context,
        builder: (context) => SimpleDialog(
          title: Text(title),
          children: [
            RadioGroup<Duration>(
              groupValue: current,
              onChanged: (skip) => Navigator.of(context).pop(skip),
              child: Column(
                children: [
                  for (final skip in Settings.skips)
                    RadioListTile(
                      value: skip,
                      title: Text('${skip.inSeconds} seconds'),
                    ),
                ],
              ),
            ),
          ],
        ),
      );
      if (chosen != null) onChanged(chosen);
    },
  );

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
                  '${formatAgo(clock.now().difference(updatedAt))}',
      ),
      enabled: !isUpdating,
      onTap: store.library.refresh,
    );
  }

  Future<void> _removeAccount(BuildContext context) async {
    final navigator = Navigator.of(context);
    final unsynced = await store.countUnsynced();
    if (!context.mounted) return;
    final isSure = await confirm(
      context,
      title: 'Remove account?',
      text:
          'This deletes your library, downloads, bookmarks, and listening '
          'progress from this device. ${_describeLoss(unsynced)}\n\n'
          'Your books stay in your Libro.fm account.',
      action: 'Remove',
    );
    if (!isSure) return;
    store.removeAccount();
    navigator.popUntil((route) => route.isFirst);
  }
}

/// What isn't in Libro.fm yet, and would be gone.
String _describeLoss(UnsyncedCounted? unsynced) => [
  _describeLostPositions(unsynced?.positions),
  switch (unsynced?.bookmarks) {
    0 => null,
    1 => '1 bookmark is only on this device, and will be lost.',
    final count? =>
      '$count bookmarks are only on this device, and will be lost.',
    null => 'Bookmarks that you added here will be lost.',
  },
].nonNulls.join(' ');

String _describeLostPositions(int? unsynced) => switch (unsynced) {
  0 => 'Your place in every book is saved in Libro.fm.',
  1 =>
    "Your place in 1 book isn't saved in Libro.fm yet, and will be lost. "
        'Update your library first to keep it.',
  final count? =>
    "Your place in $count books isn't saved in Libro.fm yet, and will be "
        'lost. Update your library first to keep them.',
  null => "Listening progress that isn't saved in Libro.fm yet will be lost.",
};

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
