import 'dart:async';
import 'dart:isolate';

import 'package:libroam/engine/engine.dart';
import 'package:libroam/engine/report.dart';
import 'package:libroam/model/messages.dart';

/// Entry point of the engine isolate. Sends where to send commands to [events]
/// first, and only [EngineEvent]s after that.
///
/// An error that nothing expected is logged, and the engine continues. It would
/// end the isolate otherwise.
void runEngine(SendPort events) => runZonedGuarded(() {
  final commands = ReceivePort('commands');
  try {
    final engine = Engine(events.send);
    commands.listen((command) => engine.handle(command as Command));
  } catch (error, stack) {
    report(error, stack);
    commands.close();
    return events.send(EngineFailed(describe(error)));
  }
  events.send(commands.sendPort);
}, report);
