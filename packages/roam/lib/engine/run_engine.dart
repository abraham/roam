import 'dart:async';
import 'dart:io';
import 'dart:isolate';
import 'dart:ui';

import 'package:dio/dio.dart';
import 'package:flutter/services.dart';
import 'package:path_provider/path_provider.dart';
import 'package:roam/engine/accounts/accounts.dart';
import 'package:roam/engine/database/database.dart';
import 'package:roam/engine/engine.dart';
import 'package:roam/engine/report.dart';
import 'package:roam/model/messages.dart';

/// Where to send events, and what lets the isolate use plugins.
typedef EngineArguments = (SendPort, RootIsolateToken);

/// Entry point of the engine isolate.
void runEngine(EngineArguments arguments) => runEngineWith(arguments);

/// Sends where to send commands first, and only [EngineEvent]s after that.
///
/// An error that nothing expected is logged, and the engine continues. It would
/// end the isolate otherwise.
///
/// [adapter] answers requests in place of the network. [signIn] is done if there is
/// no account. [hardcoverId] is what Hardcover knows this app by, which isn't secret.
/// Without it, no account of Hardcover can be connected.
void runEngineWith(
  EngineArguments arguments, {
  HttpClientAdapter? adapter,
  SignIn? signIn,
  String hardcoverId = const String.fromEnvironment('HARDCOVER_CLIENT_ID'),
}) => runZonedGuarded(
  () => _run(arguments, adapter, signIn, hardcoverId),
  report,
);

Future<void> _run(
  EngineArguments arguments,
  HttpClientAdapter? adapter,
  SignIn? signIn,
  String hardcoverId,
) async {
  final (events, token) = arguments;
  try {
    BackgroundIsolateBinaryMessenger.ensureInitialized(token);
    DartPluginRegistrant.ensureInitialized();

    final folder = await getApplicationSupportDirectory();
    final cache = await getApplicationCacheDirectory();
    final database = AppDatabase.open('${folder.path}/roam.db');
    final engine = Engine(
      events.send,
      database: database,
      tokens: const SecureTokenStore('access_token'),
      hardcoverId: hardcoverId,
      hardcoverTokens: const SecureTokenStore('hardcover_tokens'),
      hardcoverSignIn: const SecureTokenStore('hardcover_sign_in'),
      dio: _dio(adapter),
      fileDio: _dio(adapter),
      folder: Directory('${folder.path}/books'),
      coverCache: Directory('${cache.path}/covers'),
      freeSpace: _freeSpace,
    );
    log('ENGINE_STARTED');
    final commands = ReceivePort('commands');
    events.send(commands.sendPort);
    engine.start();
    if (signIn != null && database.readAccount() == null) engine.handle(signIn);
    commands.listen((command) => engine.handle(command as Command));
  } catch (error, stack) {
    // Without the database, there is nothing it can do.
    report(error, stack);
    events.send(EngineFailed(describe(error)));
  }
}

/// Dart can't find this out itself. Answered by `DartRuntime`.
Future<int?> _freeSpace() async {
  try {
    return await const MethodChannel('dev.abraham.roam/storage')
        .invokeMethod<int>('freeSpace');
  } on PlatformException catch (error, stack) {
    report(error, stack);
    return null;
  }
}

Dio _dio(HttpClientAdapter? adapter) {
  const timeout = Duration(seconds: 30);
  final dio = Dio(
    BaseOptions(connectTimeout: timeout, receiveTimeout: timeout),
  );
  if (adapter != null) dio.httpClientAdapter = adapter;
  return dio;
}
