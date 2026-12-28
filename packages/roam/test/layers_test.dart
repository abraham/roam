import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

/// Keeps the import rules in `docs/architecture.md`.
void main() {
  final files = {
    for (final file in Directory('lib').listSync(recursive: true))
      if (file is File && file.path.endsWith('.dart'))
        file.path.replaceAll(r'\', '/'): {
          for (final match in RegExp(
            r'''^\s*(?:import|export)\s+['"]([^'"]+)['"]''',
            multiLine: true,
          ).allMatches(file.readAsStringSync()))
            match[1]!,
        },
  };

  /// The imports in [folder] that start with any of [forbidden].
  List<String> breaking(String folder, List<String> forbidden) => [
    for (final MapEntry(key: file, value: imports) in files.entries)
      if (file.startsWith(folder))
        for (final import in imports)
          if (forbidden.any(import.startsWith)) '$file imports $import',
  ];

  const engine = 'package:roam/engine/';
  const ui = 'package:roam/ui/';
  const requestsAndStorage = [
    'package:dio/',
    'package:flutter_secure_storage/',
    'package:path_provider/',
    'package:sqlite3/',
  ];

  test('the UI makes no requests, stores nothing, and skips the client', () {
    expect(breaking('lib/ui/', [engine, ...requestsAndStorage]), isEmpty);
  });

  test('the model does no I/O and knows no other layer', () {
    expect(
      breaking('lib/model/', [
        'dart:io',
        engine,
        ui,
        'package:roam/browser/',
        'package:roam/jobs/',
        'package:roam/playback/',
        ...requestsAndStorage,
      ]),
      isEmpty,
    );
  });

  test('the engine knows nothing about the UI isolate', () {
    expect(
      breaking('lib/engine/', [
        ui,
        'package:roam/browser/',
        'package:roam/jobs/',
        'package:roam/playback/',
      ]),
      isEmpty,
    );
  });

  test('the app uses nothing of the engine but its start', () {
    expect(
      breaking('lib/', [
        engine,
      ]).where((line) => !line.startsWith('lib/engine/')),
      ['lib/engine_client.dart imports ${engine}run_engine.dart'],
    );
  });

  test('the clients of services are used only in the engine', () {
    expect(
      breaking('lib/', [
        'package:hardcover/',
        'package:librofm/',
      ]).where((line) => !line.startsWith('lib/engine/')),
      isEmpty,
    );
  });

  test('the time comes from a clock that tests can set', () {
    expect(
      files.keys.where(
        (file) =>
            File(file)
                .readAsStringSync()
                .contains(RegExp(r'DateTime\.(now|timestamp)\b')),
      ),
      isEmpty,
    );
  });

  test('engine domains use each other only through their entry files', () {
    final wrong = <String>[];
    for (final MapEntry(key: file, value: imports) in files.entries) {
      for (final import in imports.where((i) => i.startsWith(engine))) {
        final [domain, ...rest] = import.substring(engine.length).split('/');
        final isPrivate = rest.isNotEmpty && rest.join('/') != '$domain.dart';
        if (isPrivate && !file.startsWith('lib/engine/$domain/')) {
          wrong.add('$file imports $import');
        }
      }
    }
    expect(wrong, isEmpty);
  });
}
