import 'dart:async';
import 'dart:isolate';

import 'package:flutter_test/flutter_test.dart';
import 'package:libroam/engine_client.dart';
import 'package:libroam/model/messages.dart';

/// Answers each command, except that it stops when asked for view 0.
void _engine(SendPort events) {
  final commands = ReceivePort();
  events.send(commands.sendPort);
  commands.listen((command) {
    final viewId = (command as OpenLibrary).viewId;
    if (viewId == 0) return commands.close();
    events.send(LibraryLoaded(viewId, const []));
  });
}

void _cannotStart(SendPort events) => events.send(const EngineFailed('test'));

void main() {
  /// The events of a client, one at a time.
  (EngineClient, Future<EngineEvent> Function()) start([
    void Function(SendPort)? run,
  ]) {
    final controller = StreamController<EngineEvent>();
    final events = StreamIterator(controller.stream);
    return (
      run == null
          ? EngineClient(controller.add)
          : EngineClient(controller.add, run: run),
      () async {
        await events.moveNext().timeout(const Duration(seconds: 10));
        return events.current;
      },
    );
  }

  test('the real engine answers what was asked before it was ready', () async {
    final (client, next) = start();
    client.send(const OpenLibrary(7));
    final event = await next() as LibraryLoaded;
    expect(event.viewId, 7);
    expect(event.books, isEmpty);
  });

  test('says when the engine stops, and can start another', () async {
    final (client, next) = start(_engine);
    client.send(const OpenLibrary(1));
    expect((await next() as LibraryLoaded).viewId, 1);

    client.send(const OpenLibrary(0));
    expect(await next(), isA<EngineFailed>());

    // The one before the restart is meant for the engine that is gone.
    client
      ..send(const OpenLibrary(2))
      ..restart()
      ..send(const OpenLibrary(3));
    expect((await next() as LibraryLoaded).viewId, 3);
  });

  test('says once when the engine cannot start', () async {
    final (client, next) = start(_cannotStart);
    expect((await next() as EngineFailed).reason, 'test');
    client.restart();
    expect((await next() as EngineFailed).reason, 'test');

    final another = next();
    await expectLater(
      another.timeout(const Duration(milliseconds: 500)),
      throwsA(isA<TimeoutException>()),
    );
  });
}
