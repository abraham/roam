import 'package:clock/clock.dart';
import 'package:flutter/services.dart' show appBuildName;
import 'package:material_ui/material_ui.dart';
import 'package:roam/model/account_state.dart';
import 'package:roam/model/catalog_state.dart';
import 'package:roam/model/messages.dart';
import 'package:roam/model/remote_data.dart';
import 'package:roam/model/settings.dart';
import 'package:roam/ui/book_actions.dart';
import 'package:roam/ui/confirm.dart';
import 'package:roam/ui/downloads_page.dart';
import 'package:roam/ui/match_page.dart';
import 'package:roam/ui/page_bar.dart';
import 'package:roam/ui/speed_sheet.dart';
import 'package:roam/ui/stores/app_store.dart';
import 'package:roam/ui/time.dart';

void openSettings(BuildContext context, AppStore store) => Navigator.of(context)
    .push(MaterialPageRoute<void>(builder: (context) => SettingsPage(store)));

class SettingsPage extends StatelessWidget {
  const SettingsPage(this.store, {super.key});

  final AppStore store;

  @override
  Widget build(BuildContext context) => Scaffold(
    extendBodyBehindAppBar: true,
    appBar: const PageBar(title: Text('Settings')),
    body: ListenableBuilder(
      listenable: Listenable.merge([
        store.account.account,
        store.library.refreshState,
        store.library.updatedAt,
        store.settings,
        store.catalog.state,
        store.catalog.connectState,
        store.catalog.count,
      ]),
      builder: (context, _) => PageList(
        SliverList.list(
          children: [
            if (store.account.account.value case final HasAccount account)
              ..._account(context, account),
            if (store.account.account.value is HasAccount) ..._catalog(context),
            const _Header('Listening'),
            ..._listening(context, store.settings.value),
            const _Header('About'),
            const ListTile(
              leading: Icon(Icons.info_outline),
              title: Text('Roam ${appBuildName ?? '(development)'}'),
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
                applicationName: 'Roam',
                applicationVersion: appBuildName,
              ),
            ),
          ],
        ),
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

  List<Widget> _catalog(BuildContext context) =>
      switch (store.catalog.state.value) {
        CatalogState.unavailable => const [],
        CatalogState.disconnected => [
          const _Header('Series and authors'),
          _connect(context),
        ],
        CatalogState.connected => [
          const _Header('Series and authors'),
          ListTile(
            leading: const Icon(Icons.auto_stories_outlined),
            title: const Text('Hardcover'),
            subtitle: Text(switch (store.catalog.count.value) {
              CatalogCounted(isRunning: true) =>
                'Connected. Looking up your books…',
              CatalogCounted(:final found, :final total) when total > 0 =>
                'Connected. It knows $found of ${formatCount(total, 'book')}.',
              _ => 'Connected',
            }),
            // To see which ones it doesn't know.
            trailing: _hasMissing
                ? const Icon(Icons.chevron_right_rounded)
                : null,
            onTap: _hasMissing ? () => openNotFound(context, store) : null,
          ),
          ListTile(
            leading: const Icon(Icons.link_off_rounded),
            title: const Text('Disconnect Hardcover'),
            subtitle: const Text('Your books and progress stay as they are.'),
            onTap: store.catalog.disconnect,
          ),
        ],
      };

  bool get _hasMissing => switch (store.catalog.count.value) {
    CatalogCounted(:final missing, isRunning: false) => missing.isNotEmpty,
    _ => false,
  };

  Widget _connect(BuildContext context) {
    final isConnecting = store.catalog.connectState.value is Pending;
    return ListTile(
      leading: const Icon(Icons.auto_stories_outlined),
      title: const Text('Connect Hardcover'),
      subtitle: Text(
        isConnecting
            ? 'Connecting…'
            : 'For the books of a series that you don\'t have.',
      ),
      enabled: !isConnecting,
      onTap: () async {
        final isSure = await confirm(
          context,
          title: 'Connect Hardcover?',
          text:
              'Hardcover is a website that knows which books belong to a '
              'series, and who wrote them. To look up yours, Roam sends their '
              'ISBNs, titles, and authors to it.\n\n'
              'You need an account there, which is free. Roam can only read '
              'what everyone can see, and not your own books or reviews.',
          action: 'Continue',
        );
        if (isSure) store.retry(store.catalog.connect);
      },
    );
  }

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
