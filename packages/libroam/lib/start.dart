import 'package:flutter/widgets.dart';
import 'package:libroam/engine_client.dart';
import 'package:libroam/jobs/download_jobs.dart';
import 'package:libroam/playback/player.dart';
import 'package:libroam/ui/app.dart';
import 'package:libroam/ui/stores/app_store.dart';

/// Connects the engine, Android, and the UI.
///
/// Android also runs this without a screen, to download or play.
void start({EngineClient Function(EventHandler)? startEngine}) {
  late final AppStore store;
  // Before Flutter's binding, so the engine works while Flutter starts.
  final engine = (startEngine ?? EngineClient.new)(
    (event) => store.handle(event),
  );
  WidgetsFlutterBinding.ensureInitialized();
  store = AppStore(
    engine.send,
    player: AndroidPlayer(),
    jobs: AndroidDownloadJobs(),
    restartEngine: engine.restart,
  )..start();
  runApp(LibroamApp(store));
}
