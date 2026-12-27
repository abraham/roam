import 'package:flutter/widgets.dart';
import 'package:libroam/engine_client.dart';
import 'package:libroam/frame_recorder.dart';
import 'package:libroam/jobs/download_jobs.dart';
import 'package:libroam/jobs/refresh_jobs.dart';
import 'package:libroam/playback/player.dart';
import 'package:libroam/ui/app.dart';
import 'package:libroam/ui/stores/app_store.dart';

/// Connects the engine, Android, and the UI.
///
/// Android also runs this without a screen, to download, refresh, or play.
AppStore start({EngineClient Function(EventHandler)? startEngine}) {
  late final AppStore store;
  FrameRecorder? recorder;
  // Before Flutter's binding, so the engine works while Flutter starts.
  final engine = (startEngine ?? EngineClient.new)(
    (event) => switch (recorder) {
      null => store.handle(event),
      final recorder => recorder.timeEvent(event, () => store.handle(event)),
    },
  );
  WidgetsFlutterBinding.ensureInitialized();
  if (FrameRecorder.enabled) recorder = FrameRecorder();
  store = AppStore(
    switch (recorder) {
      null => engine.send,
      final recorder => (command) {
        recorder.seeCommand(command);
        engine.send(command);
      },
    },
    player: AndroidPlayer(),
    jobs: AndroidDownloadJobs(),
    refreshJobs: AndroidRefreshJobs(),
    restartEngine: engine.restart,
  )..start();
  recorder?.watch(store);
  runApp(LibroamApp(store, observers: [?recorder]));
  return store;
}
