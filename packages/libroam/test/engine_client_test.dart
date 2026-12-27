import 'dart:async';
import 'dart:isolate';

import 'package:flutter_test/flutter_test.dart';
import 'package:libroam/engine/run_engine.dart';
import 'package:libroam/engine_client.dart';
import 'package:libroam/model/messages.dart';

/// Answers each command, except that it stops when asked for view 0.
void _engine(EngineArguments arguments) {
  final (events, _) = arguments;
  final commands = ReceivePort();
  events.send(commands.sendPort);
  commands.listen((command) {
    final viewId = (command as OpenLibrary).viewId;
    if (viewId == 0) return commands.close();
    events.send(LibraryLoaded(viewId, const []));
  });
}

void _cannotStart(EngineArguments arguments) =>
    arguments.$1.send(const EngineFailed('test'));

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  /// The events of a client, one at a time.
  (EngineClient, Future<EngineEvent> Function()) start(
    void Function(EngineArguments) run,
  ) {
    final controller = StreamController<EngineEvent>();
    final events = StreamIterator(controller.stream);
    return (
      EngineClient(controller.add, run: run),
      () async {
        await events.moveNext().timeout(const Duration(seconds: 10));
        return events.current;
      },
    );
  }

  test('says when the engine stops, and can start another', () async {
    final (client, next) = start(_engine);
    // Before it is ready.
    client.send(const OpenLibrary(1));
    expect((await next() as LibraryLoaded).viewId, 1);

    client.send(const OpenLibrary(0));
    expect(await next(), isA<EngineFailed>());

    // The one before the restart is meant for the engine that is gone.
    client
      ..send(const OpenLibrary(2))
      ..restart()
      ..send(const OpenLibrary(3));
    final failed = await next() as CommandFailed;
    expect((failed.command as OpenLibrary).viewId, 2);
    expect((await next() as LibraryLoaded).viewId, 3);
  });

  test('says once when the engine cannot start', () async {
    final (client, next) = start(_cannotStart);
    expect((await next() as EngineFailed).reason, 'test');
    // What waits for it isn't lost silently.
    client
      ..restart()
      ..send(const EditBookmark('a', 'Good'));
    expect((await next() as EngineFailed).reason, 'test');
    expect((await next() as CommandFailed).command, isA<EditBookmark>());

    await expectLater(
      next().timeout(const Duration(milliseconds: 500)),
      throwsA(isA<TimeoutException>()),
    );
  });
}
