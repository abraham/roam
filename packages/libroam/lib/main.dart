import 'package:flutter/widgets.dart';
import 'package:libroam/engine_client.dart';
import 'package:libroam/ui/app.dart';
import 'package:libroam/ui/stores/app_store.dart';

void main() {
  late final AppStore store;
  // Before Flutter's binding, so the engine works while Flutter starts.
  final engine = EngineClient((event) => store.handle(event));
  store = AppStore(engine.send, restartEngine: engine.restart)..start();
  runApp(LibroamApp(store));
}
