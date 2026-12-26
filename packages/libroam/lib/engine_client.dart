import 'dart:async';
import 'dart:isolate';
import 'dart:ui';

import 'package:libroam/engine/run_engine.dart';
import 'package:libroam/model/messages.dart';

typedef EventHandler = void Function(EngineEvent);

/// Starts the engine isolate, and carries messages to and from it.
///
/// If the engine can't start, or stops, there is one [EngineFailed]. Commands do
/// nothing after that, until [restart].
final class EngineClient {
  EngineClient(this._onEvent, {this._run = runEngine}) {
    unawaited(_start());
  }

  final EventHandler _onEvent;
  final void Function(EngineArguments) _run;

  /// The commands that were sent before the engine was ready.
  final _waiting = <Command>[];

  /// New for each engine, so nothing arrives from an earlier one. Null while
  /// there is no engine.
  RawReceivePort? _events;
  Isolate? _isolate;
  SendPort? _commands;

  void send(Command command) {
    if (_events == null) return;
    final commands = _commands;
    commands == null ? _waiting.add(command) : commands.send(command);
  }

  /// Starts a new engine, which knows nothing about earlier commands.
  void restart() {
    _stop();
    unawaited(_start());
  }

  Future<void> _start() async {
    final events = _events = RawReceivePort();
    events.handler = _receive;
    try {
      final isolate = await Isolate.spawn(
        _run,
        (events.sendPort, RootIsolateToken.instance!),
        debugName: 'engine',
        onExit: events.sendPort,
      );
      // It can have failed or been restarted before this.
      _events == events ? _isolate = isolate : isolate.kill();
    } on IsolateSpawnException {
      if (_events == events) _fail(const EngineFailed('IsolateSpawnException'));
    }
  }

  void _stop() {
    _events?.close();
    _events = null;
    _isolate?.kill();
    _isolate = null;
    _commands = null;
    _waiting.clear();
  }

  void _fail(EngineFailed event) {
    _stop();
    _onEvent(event);
  }

  void _receive(Object? message) {
    switch (message) {
      case final EngineFailed event:
        _fail(event);
      case final EngineEvent event:
        _onEvent(event);
      case final SendPort commands:
        _commands = commands;
        _waiting
          ..forEach(commands.send)
          ..clear();
      // The isolate ended.
      case null:
        _fail(const EngineFailed('Stopped'));
    }
  }
}
