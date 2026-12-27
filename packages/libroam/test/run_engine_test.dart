import 'dart:io';
import 'dart:isolate';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:libroam/engine/run_engine.dart';
import 'package:libroam/model/account_state.dart';
import 'package:libroam/model/messages.dart';
import 'package:libroam/model/settings.dart';
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';

final class _Paths extends PathProviderPlatform {
  _Paths(this.path);

  final String path;

  @override
  Future<String?> getApplicationSupportPath() async => path;

  @override
  Future<String?> getApplicationCachePath() async => path;
}

/// Runs the engine in the isolate of the test, since plugins can't be replaced in
/// another one.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory folder;
  late ReceivePort port;

  setUp(() {
    folder = Directory.systemTemp.createTempSync();
    PathProviderPlatform.instance = _Paths(folder.path);
    port = ReceivePort();
  });
  tearDown(() {
    port.close();
    folder.deleteSync(recursive: true);
  });

  Stream<Object?> start() {
    runEngine((port.sendPort, RootIsolateToken.instance!));
    return port;
  }

  test('says where to send commands, and whose books there are', () async {
    final events = await start().take(3).toList();
    expect(events.first, isA<SendPort>());
    expect((events[1] as SettingsChanged).settings, const Settings());
    expect((events.last as AccountChanged).account, isA<NoAccount>());
  });

  test('says so when it cannot open the database, and leaves it', () async {
    final file = File('${folder.path}/libroam.db')
      ..writeAsStringSync('private ' * 1000);
    final failed = await start().first as EngineFailed;
    expect(failed.reason, 'SqliteException 26');
    expect(file.readAsStringSync(), startsWith('private'));
  });
}
