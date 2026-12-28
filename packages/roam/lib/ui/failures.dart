import 'package:material_ui/material_ui.dart';
import 'package:roam/model/catalog_state.dart';
import 'package:roam/model/messages.dart';
import 'package:roam/model/remote_data.dart';
import 'package:roam/ui/stores/app_store.dart';
import 'package:roam/ui/stores/playback_store.dart';

/// Says on every page that something the listener did failed, and lets them try again.
/// Also how connecting Hardcover went, since that can end on any of them.
class Failures extends StatefulWidget {
  const Failures(this.store, {required this.child, super.key});

  final AppStore store;
  final Widget child;

  @override
  State<Failures> createState() => _FailuresState();
}

class _FailuresState extends State<Failures> {
  AppStore get _store => widget.store;

  /// Says that a book didn't start.
  ScaffoldFeatureController<SnackBar, SnackBarClosedReason>? _notStarted;

  @override
  void initState() {
    super.initState();
    _store.failed.addListener(_showFailed);
    _store.playback.startState.addListener(_showNotStarted);
    _store.catalog.connectState.addListener(_showConnected);
  }

  @override
  void dispose() {
    _store.failed.removeListener(_showFailed);
    _store.playback.startState.removeListener(_showNotStarted);
    _store.catalog.connectState.removeListener(_showConnected);
    super.dispose();
  }

  /// In a banner, since others would replace a snack bar.
  void _showFailed() {
    final messenger = ScaffoldMessenger.of(context)..clearMaterialBanners();
    final text = switch (_store.failed.value) {
      [] => null,
      [final command] => _describe(command),
      final commands => "${commands.length} changes couldn't be saved.",
    };
    if (text == null) return;
    messenger.showMaterialBanner(
      MaterialBanner(
        leading: const Icon(Icons.error_outline_rounded),
        content: Semantics(
          liveRegion: true,
          child: Text('$text Check that this device has free space.'),
        ),
        actions: [
          TextButton(
            onPressed: _store.forgetFailed,
            child: const Text('Dismiss'),
          ),
          TextButton(
            onPressed: _store.repeatFailed,
            child: const Text('Retry'),
          ),
        ],
      ),
    );
  }

  void _showNotStarted() {
    // It is about the start before.
    _notStarted?.close();
    _notStarted = null;
    final problem = switch (_store.playback.startState.value) {
      Failure(:final error) => error,
      Initial() || Pending() || Success() => null,
    };
    if (problem == null) return;
    // Right away, since one that waits behind another can't be closed.
    final messenger = ScaffoldMessenger.of(context)
      ..clearSnackBars()
      ..removeCurrentSnackBar();
    final bar = _notStarted = messenger.showSnackBar(switch (problem) {
      StartProblem.audioMissing => const SnackBar(
        content: Text(
          'The download of this book is gone. Download it again to listen.',
        ),
      ),
      StartProblem.failed => SnackBar(
        content: const Text("The book couldn't be started."),
        persist: false,
        action: SnackBarAction(label: 'Retry', onPressed: _store.startAgain),
      ),
    });
    bar.closed.whenComplete(() {
      if (_notStarted == bar) _notStarted = null;
    });
  }

  void _showConnected() {
    final text = switch (_store.catalog.connectState.value) {
      Initial() || Pending() => null,
      Success() => 'Hardcover is connected.',
      Failure(:final error) => switch (error) {
        ConnectProblem.unreachable =>
          "Hardcover can't be reached. Check your connection, and connect it "
              'again.',
        ConnectProblem.noBrowser => 'Connecting Hardcover needs a browser.',
        ConnectProblem.cancelled || ConnectProblem.failed =>
          "Hardcover couldn't be connected. Try again later.",
      },
    };
    if (text == null) return;
    ScaffoldMessenger.of(context)
      ..clearSnackBars()
      ..showSnackBar(SnackBar(content: Text(text)));
  }

  static String _describe(Command command) => switch (command) {
    DownloadBook() => "The book couldn't be downloaded.",
    RemoveDownload() => "The download couldn't be removed completely.",
    EditBookmark() => "Your note couldn't be saved.",
    DeleteBookmark() => "The bookmark couldn't be deleted.",
    SetSpeed() => "The speed couldn't be saved.",
    ChangeSettings() => "The settings couldn't be saved.",
    SignOut() => "Signing out didn't work.",
    RemoveAccount() => "The account couldn't be removed.",
    DisconnectCatalog() => "Hardcover couldn't be disconnected.",
    _ => "The change couldn't be saved.",
  };

  @override
  Widget build(BuildContext context) => widget.child;
}
