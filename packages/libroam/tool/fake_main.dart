// Runs the app with a made-up Libro.fm, to try it without an account:
//
//     flutter run -t tool/fake_main.dart
//
// Sign in with any email and `password`. Books take about half a minute to
// download, and are three hours of beeps.
import 'package:libroam/engine/run_engine.dart';
import 'package:libroam/engine_client.dart';
import 'package:libroam/start.dart';

import '../test/fake_libro_fm.dart';

void main() =>
    start(startEngine: (onEvent) => EngineClient(onEvent, run: _runFakeEngine));

void _runFakeEngine(EngineArguments arguments) => runEngineWith(
  arguments,
  adapter: FakeLibroFm(bookCount: 50, trackCount: 36, bytesPerSecond: 3000000),
);
